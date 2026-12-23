import AppKit
import Observation
import OpenAPIRuntime
import TarnFSKit

/// The state of the app: whether it is signed in to a drive, and how it gets there.
@MainActor @Observable
final class AppModel {
    enum State: Equatable {
        case loading
        case signedOut(SignInProblem?)
        /// Asking whether there is a drive at the address.
        case connecting(host: String)
        case waitingForBrowser
        /// The browser answered; the code is being exchanged.
        case finishingSignIn
        case signedIn(username: String, server: ServerAddress)
    }

    /// Only the address is remembered here; everything else is in the Keychain.
    static let serverDefaultsKey = "serverAddress"

    private(set) var state = State.loading
    var serverText: String
    /// The approve page of the running sign-in. It holds the `state`, so it is never shown or logged.
    private(set) var approveURL: URL?
    private(set) var isSigningOut = false
    /// The saved sign-in could not be deleted. Signing out again retries.
    private(set) var signOutFailed = false
    /// There is never more than one, because refresh tokens work once.
    @ObservationIgnored private(set) var session: Session?
    /// Asks the server about a restored sign-in.
    @ObservationIgnored private(set) var serverCheck: Task<Void, Never>?

    @ObservationIgnored private let store: any CredentialStore
    @ObservationIgnored private let transport: any ClientTransport
    @ObservationIgnored private let openBrowser: @MainActor (URL) -> Bool
    @ObservationIgnored private let startListener: @Sendable () async throws -> any SignInListener
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let preflightRetry: Preflight.Retry
    @ObservationIgnored private var isRestoring = false
    @ObservationIgnored private var attempt: Task<Void, Never>?

    init(
        store: any CredentialStore,
        transport: any ClientTransport,
        openBrowser: @escaping @MainActor (URL) -> Bool,
        startListener: @escaping @Sendable () async throws -> any SignInListener,
        defaults: UserDefaults,
        preflightRetry: Preflight.Retry = Preflight.Retry()
    ) {
        self.store = store
        self.transport = transport
        self.openBrowser = openBrowser
        self.startListener = startListener
        self.defaults = defaults
        self.preflightRetry = preflightRetry
        serverText = defaults.string(forKey: Self.serverDefaultsKey) ?? ""
    }

    static func live() -> AppModel {
        AppModel(
            store: KeychainStore(),
            transport: DriveTransport.shared,
            openBrowser: { NSWorkspace.shared.open($0) },
            startListener: { try await LoopbackListener.start() },
            defaults: .standard)
    }

    /// Takes up the saved sign-in at once, then asks the server whether it still counts.
    func restore() async {
        guard state == .loading, !isRestoring else { return }
        isRestoring = true
        do {
            if let signIn = try await store.load() {
                let session = Session(signIn: signIn, store: store, transport: transport)
                adopt(session)
                // The device may have been revoked since. The session signs out if the sign-in is refused;
                // being offline or a server that fails changes nothing.
                serverCheck = Task { _ = try? await session.api.me() }
            } else {
                state = .signedOut(nil)
            }
        } catch {
            state = .signedOut(.drive(.storage))
        }
    }

    func signIn() {
        guard case .signedOut = state else { return }
        let server: ServerAddress
        do throws(ServerAddressError) {
            server = try ServerAddress(serverText)
        } catch {
            state = .signedOut(.address(error))
            return
        }
        defaults.set(server.url.absoluteString, forKey: Self.serverDefaultsKey)
        state = .connecting(host: server.url.host() ?? "")

        let previous = attempt
        attempt = Task {
            // A cancelled attempt ends first: it may still be taking its sign-in back.
            await previous?.value
            await run(signingInTo: server)
        }
    }

    /// Whether a sign-in is running, which can be cancelled.
    private var isSigningIn: Bool {
        switch state {
        case .connecting, .waitingForBrowser, .finishingSignIn: true
        case .loading, .signedOut, .signedIn: false
        }
    }

    func cancelSignIn() {
        guard isSigningIn else { return }
        attempt?.cancel()
        approveURL = nil
        state = .signedOut(nil)
    }

    func openBrowserAgain() {
        guard state == .waitingForBrowser, let approveURL else { return }
        _ = openBrowser(approveURL)
    }

    func signOut() async {
        guard case .signedIn = state, let session, !isSigningOut else { return }
        isSigningOut = true
        signOutFailed = false
        defer { isSigningOut = false }
        do {
            let serverTold = try await session.signOut()
            self.session = nil
            state = .signedOut(serverTold ? nil : .serverNotTold)
        } catch {
            signOutFailed = true
        }
    }

    private func run(signingInTo server: ServerAddress) async {
        do {
            let session = try await browserSignIn(to: server)
            guard !Task.isCancelled else {
                // Cancelled too late to stop it, so it is undone.
                _ = try? await session.signOut()
                return
            }
            approveURL = nil
            adopt(session)
        } catch {
            guard !Task.isCancelled else { return }
            approveURL = nil
            state = .signedOut(Self.problem(for: error))
        }
    }

    private func browserSignIn(to server: ServerAddress) async throws -> Session {
        try Task.checkCancellation()
        try await Preflight.check(server, transport: transport, retry: preflightRetry)
        try Task.checkCancellation()
        let listener = try await startListener()
        let request = SignInRequest(server: server, loopbackPort: listener.port)
        let code: String
        do {
            try Task.checkCancellation()
            approveURL = request.approveURL
            state = .waitingForBrowser
            guard openBrowser(request.approveURL) else { throw SignInProblem.browserNotOpened }
            code = try await listener.code(for: request)
        } catch {
            await listener.close()
            throw error
        }
        try Task.checkCancellation()
        approveURL = nil
        state = .finishingSignIn
        return try await SignIn.complete(request, code: code, store: store, transport: transport)
    }

    private func adopt(_ session: Session) {
        self.session = session
        signOutFailed = false
        state = .signedIn(username: session.username, server: session.server)
        Task { [weak self] in
            for await change in await session.states() where change == .signedOut {
                self?.ended(session)
            }
        }
    }

    /// The server no longer accepts the sign-in.
    private func ended(_ ended: Session) {
        guard session === ended, !isSigningOut, case .signedIn = state else { return }
        session = nil
        state = .signedOut(.drive(.unauthenticated))
    }

    private static func problem(for error: any Error) -> SignInProblem? {
        switch error {
        case let problem as SignInProblem: problem
        case SignInListenerError.denied: .drive(.signInDenied(reason: "access_denied"))
        case SignInListenerError.otherIssuer: .otherServer
        case SignInListenerError.noIssuer: .serverTooOld
        case SignInListenerError.timedOut: .timedOut
        case SignInListenerError.unavailable: .listenerUnavailable
        case let error as TarnFSError: .drive(error)
        case is CancellationError: nil
        default: .drive(.unexpectedAnswer)
        }
    }
}
