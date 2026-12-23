import Foundation
import OpenAPIRuntime

/// A signed-in device: hands out access tokens and keeps the saved sign-in up to date.
///
/// Refresh tokens work once, so there must be only one `Session` for a saved sign-in.
public actor Session: Redacted {
    public enum State: Sendable, Equatable {
        case signedIn
        case signedOut
    }

    /// A token with less time left than this is replaced before it is used.
    static let expiryMargin: TimeInterval = 60
    /// How long revoking a device may take before it is given up.
    public static let defaultRevokeLimit = Duration.seconds(5)

    public nonisolated let server: ServerAddress
    public nonisolated let username: String
    private nonisolated let transport: any ClientTransport
    private let tokens: TokenService
    private let store: any CredentialStore
    private let now: @Sendable () -> Date
    private let revokeLimit: Duration

    /// `nil` once signed out.
    private var signIn: SavedSignIn?
    /// Whether the store is behind `signIn`.
    private var unsaved = false
    /// Whether the server did not confirm the revoke. Kept for a second try at signing out.
    private var revokeFailed = false
    private var refreshTask: Task<String, any Error>?
    private var lastWrite: Task<Bool, Never>?
    private var observers: [UUID: AsyncStream<State>.Continuation] = [:]

    public init(
        signIn: SavedSignIn,
        store: any CredentialStore,
        transport: any ClientTransport = DriveTransport.shared,
        now: @escaping @Sendable () -> Date = { Date() },
        revokeLimit: Duration = Session.defaultRevokeLimit
    ) {
        server = signIn.server
        username = signIn.username
        self.signIn = signIn
        self.store = store
        self.transport = transport
        self.now = now
        self.revokeLimit = revokeLimit
        tokens = TokenService(server: signIn.server, transport: transport, now: now)
    }

    /// The API of the drive, signed with this session. After a 401 it refreshes and tries once more.
    public nonisolated var api: DriveAPI {
        DriveAPI(
            serverURL: server.url, transport: transport,
            middleware: BearerAuthMiddleware(
                accessToken: { try await self.accessToken() },
                replaceToken: { try await self.accessToken(replacing: $0) }))
    }

    /// An access token that is valid now. Throws a ``TarnFSError``, or `CancellationError`.
    public func accessToken() async throws -> String {
        if refreshTask == nil {
            await save()
        }
        if let refreshTask {
            return try await refreshTask.value
        }
        let signIn = try signedIn()
        if signIn.expiresAt.timeIntervalSince(now()) > Self.expiryMargin {
            return signIn.accessToken
        }
        return try await refresh()
    }

    /// Another token than `refused`. Refreshes only if nobody has replaced that one yet.
    func accessToken(replacing refused: String) async throws -> String {
        if refreshTask == nil, try signedIn().accessToken == refused {
            return try await refresh()
        }
        return try await accessToken()
    }

    /// Revokes this device on the server if it can, and forgets the sign-in in any case.
    ///
    /// Throws ``TarnFSError/storage`` when the saved sign-in could not be deleted; call again to retry.
    ///
    /// - Returns: `false` when the server did not confirm the revoke, so it may still list this device.
    @discardableResult
    public func signOut() async throws -> Bool {
        if let deviceID = signIn?.deviceID {
            // Best effort: the person can also revoke the device in the web app.
            revokeFailed = !(await revokeDevice(deviceID, using: api, within: revokeLimit))
        }
        try await forget()
        return !revokeFailed
    }

    /// The current state, then every change. Ends after `signedOut`.
    public func states() -> AsyncStream<State> {
        let (stream, continuation) = AsyncStream.makeStream(of: State.self, bufferingPolicy: .bufferingNewest(1))
        guard signIn != nil else {
            continuation.yield(.signedOut)
            continuation.finish()
            return stream
        }
        continuation.yield(.signedIn)
        let id = UUID()
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(id) }
        }
        return stream
    }

    private func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    private func signedIn() throws -> SavedSignIn {
        guard let signIn else { throw TarnFSError.unauthenticated }
        return signIn
    }

    /// Joins the running refresh or starts one. The task is not the caller's child, so a cancelled caller
    /// neither stops it for the others nor loses the new refresh token.
    private func refresh() async throws -> String {
        let task = refreshTask ?? Task { try await self.performRefresh() }
        refreshTask = task
        return try await task.value
    }

    private func performRefresh() async throws -> String {
        defer { refreshTask = nil }
        let grant: TokenGrant
        do {
            grant = try await tokens.refresh(try signedIn().refreshToken)
        } catch is InvalidGrant {
            if signIn != nil {
                // A failed delete leaves a dead token, which ends here again at the next launch.
                try? await forget()
            }
            throw TarnFSError.unauthenticated
        }
        // Signing out while the request ran wins: the new pair is dropped.
        var next = try signedIn()
        next.accessToken = grant.accessToken
        next.refreshToken = grant.refreshToken
        next.expiresAt = grant.isBearer ? grant.expiresAt : .distantPast
        signIn = next
        unsaved = true
        await save()
        _ = try signedIn()
        guard grant.isBearer else { throw TarnFSError.unexpectedAnswer }
        return grant.accessToken
    }

    /// Saves what the store does not have yet. On failure it stays marked and is tried again later.
    private func save() async {
        guard unsaved, let signIn else { return }
        let saved = await write { [store] in try await store.save(signIn) }
        if saved, self.signIn == signIn {
            unsaved = false
        }
    }

    private func forget() async throws {
        signIn = nil
        unsaved = false
        for observer in observers.values {
            observer.yield(.signedOut)
            observer.finish()
        }
        observers = [:]
        let deleted = await write { [store] in try await store.delete() }
        guard deleted else { throw TarnFSError.storage }
    }

    /// Runs the store writes one after another, so a slow save cannot undo a later delete.
    private func write(_ operation: @escaping @Sendable () async throws -> Void) async -> Bool {
        let previous = lastWrite
        let task = Task {
            _ = await previous?.value
            do {
                try await operation()
                return true
            } catch {
                return false
            }
        }
        lastWrite = task
        return await task.value
    }
}
