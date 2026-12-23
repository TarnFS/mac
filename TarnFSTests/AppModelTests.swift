import Foundation
import TarnFSKit
import Testing

@testable import TarnFS

@MainActor
private struct Fixture {
    let store: MemoryStore
    let drive = FakeDrive()
    let browser = FakeBrowser()
    let listener = FakeListener()
    let defaults: UserDefaults
    let model: AppModel
    private let suite = "com.tarnfs.mac.tests.\(UUID().uuidString)"

    init(
        saved: SavedSignIn? = nil,
        startListener: (@Sendable () async throws -> any SignInListener)? = nil
    ) throws {
        store = MemoryStore(saved)
        defaults = try #require(UserDefaults(suiteName: suite))
        model = AppModel(
            store: store, transport: drive, openBrowser: { [browser] in browser.open($0) },
            startListener: startListener ?? { [listener] in listener }, defaults: defaults,
            preflightRetry: .init(interval: .milliseconds(10), limit: .seconds(60)))
    }

    func cleanUp() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// Signed out, with an address typed in and Sign In pressed.
    func startSigningIn() async {
        await model.restore()
        model.serverText = "drive.example"
        model.signIn()
    }
}

/// Waits for something that happens in another task.
@MainActor
private func eventually(_ condition: () async -> Bool) async throws {
    for _ in 0..<500 {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("did not happen within 5 seconds")
}

@MainActor
@Suite struct AppModelTests {
    private func isSignedIn(_ model: AppModel) -> Bool {
        if case .signedIn(let username, _) = model.state { username == "ada" } else { false }
    }

    @Test func aSavedSignInIsRestoredBeforeTheServerAnswers() async throws {
        let fixture = try Fixture(saved: try testSignIn())
        defer { fixture.cleanUp() }
        #expect(fixture.model.state == .loading)
        await fixture.drive.holdMe()

        await fixture.model.restore()
        await fixture.model.restore()

        #expect(fixture.model.state == .signedIn(username: "ada", server: try ServerAddress("drive.example")))
        try await eventually { await fixture.drive.operations == ["me"] }
        await fixture.drive.releaseMe()
        await fixture.model.serverCheck?.value
        // Asked once, however often the window appears.
        #expect(await fixture.drive.operations == ["me"])
        #expect(await fixture.store.loads == 1)
    }

    @Test func withoutASavedSignInItIsSignedOut() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }

        await fixture.model.restore()

        #expect(fixture.model.state == .signedOut(nil))
    }

    @Test func aKeychainThatCannotBeReadIsReported() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.fail(loading: true)

        await fixture.model.restore()

        #expect(fixture.model.state == .signedOut(.drive(.storage)))
    }

    @Test func httpOutsideTheLocalNetworkIsRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.model.restore()
        fixture.model.serverText = "http://drive.example"

        fixture.model.signIn()

        #expect(fixture.model.state == .signedOut(.address(.insecureHTTP)))
        #expect(SignInProblem.address(.insecureHTTP).message.contains("https"))
        #expect(fixture.browser.opened.isEmpty)
    }

    @Test func signingInThroughTheRealListener() async throws {
        let fixture = try Fixture(startListener: { try await LoopbackListener.start() })
        defer { fixture.cleanUp() }
        // The browser approves and follows the redirect.
        fixture.browser.onOpen = { url in
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard let redirect = query.first(where: { $0.name == "redirect_uri" })?.value,
                let state = query.first(where: { $0.name == "state" })?.value,
                let callback = URL(string: "\(redirect)?code=secret-code&state=\(state)&iss=https://drive.example")
            else { return }
            Task { _ = try await URLSession.shared.data(from: callback) }
        }

        await fixture.startSigningIn()
        #expect(fixture.model.state == .connecting(host: "drive.example"))
        try await eventually { isSignedIn(fixture.model) }

        #expect(await fixture.store.saved?.username == "ada")
        #expect(await fixture.drive.operations == ["me", "token", "me"])
        #expect(fixture.defaults.string(forKey: AppModel.serverDefaultsKey) == "https://drive.example")
        #expect(fixture.model.approveURL == nil)
    }

    @Test func theBrowserStaysClosedWhenThereIsNoDrive() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.drive.fail(with: .cannotFindHost)

        await fixture.startSigningIn()

        try await eventually { fixture.model.state == .signedOut(.drive(.serverUnreachable)) }
        #expect(fixture.browser.opened.isEmpty)
    }

    @Test func connectingCanBeCancelled() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        // A local server is asked again and again, so this stays connecting.
        await fixture.drive.fail(with: .cannotConnectToHost)
        await fixture.model.restore()
        fixture.model.serverText = "http://nas.local"
        fixture.model.signIn()
        try await eventually { await fixture.drive.operations.count > 2 }
        #expect(fixture.model.state == .connecting(host: "nas.local"))

        fixture.model.cancelSignIn()

        #expect(fixture.model.state == .signedOut(nil))
        #expect(fixture.browser.opened.isEmpty)
    }

    @Test func startingTwiceOpensTheBrowserOnce() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.startSigningIn()
        fixture.model.signIn()

        try await eventually { !fixture.browser.opened.isEmpty }
        fixture.listener.answer(.success("code"))
        try await eventually { isSignedIn(fixture.model) }

        #expect(fixture.browser.opened.count == 1)
    }

    @Test func theBrowserCanBeOpenedAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.startSigningIn()
        try await eventually { fixture.model.approveURL != nil }

        fixture.model.openBrowserAgain()

        #expect(fixture.browser.opened.count == 2)
        #expect(Set(fixture.browser.opened).count == 1)
        fixture.model.cancelSignIn()
    }

    @Test func cancelStopsWaiting() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.startSigningIn()
        try await eventually { fixture.model.approveURL != nil }

        fixture.model.cancelSignIn()

        #expect(fixture.model.state == .signedOut(nil))
        #expect(fixture.model.approveURL == nil)
        try await eventually { fixture.listener.isClosed }
        #expect(await fixture.drive.operations == ["me"])
    }

    @Test func cancellingAfterTheCallbackLeavesNoSignIn() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.drive.holdMe()
        await fixture.startSigningIn()
        fixture.listener.answer(.success("code"))
        try await eventually { await fixture.drive.operations == ["me", "token", "me"] }
        #expect(fixture.model.state == .finishingSignIn)
        #expect(fixture.model.approveURL == nil)

        fixture.model.cancelSignIn()
        await fixture.drive.releaseMe()

        try await eventually { await fixture.drive.operations.contains("revoke_device") }
        #expect(fixture.model.state == .signedOut(nil))
        #expect(await fixture.store.saved == nil)
        #expect(fixture.model.session == nil)
    }

    @Test(arguments: [
        (SignInListenerError.denied, SignInProblem.drive(.signInDenied(reason: "access_denied"))),
        (.otherIssuer, .otherServer),
        (.noIssuer, .serverTooOld),
        (.timedOut, .timedOut),
        (.unavailable, .listenerUnavailable),
    ])
    func aWaitThatEndsBadlyIsReported(failure: SignInListenerError, problem: SignInProblem) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.startSigningIn()

        fixture.listener.answer(.failure(failure))

        try await eventually { fixture.model.state == .signedOut(problem) }
    }

    @Test func aBrowserThatDoesNotOpenIsReported() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.browser.works = false

        await fixture.startSigningIn()

        try await eventually { fixture.model.state == .signedOut(.browserNotOpened) }
        #expect(fixture.listener.isClosed)
    }

    @Test func signingOutRevokesAndForgets() async throws {
        let fixture = try Fixture(saved: try testSignIn())
        defer { fixture.cleanUp() }
        await fixture.model.restore()
        await fixture.model.serverCheck?.value

        await fixture.model.signOut()

        #expect(fixture.model.state == .signedOut(nil))
        #expect(await fixture.store.saved == nil)
        #expect(await fixture.drive.operations == ["me", "revoke_device"])
    }

    @Test func aSignOutTheServerDoesNotHearOfSaysSo() async throws {
        let fixture = try Fixture(saved: try testSignIn())
        defer { fixture.cleanUp() }
        await fixture.model.restore()
        await fixture.drive.fail(with: .notConnectedToInternet)

        await fixture.model.signOut()

        #expect(fixture.model.state == .signedOut(.serverNotTold))
        #expect(await fixture.store.saved == nil)
    }

    @Test func aSignOutThatCannotDeleteCanBeRepeated() async throws {
        let fixture = try Fixture(saved: try testSignIn())
        defer { fixture.cleanUp() }
        await fixture.model.restore()
        await fixture.store.fail(deleting: true)

        await fixture.model.signOut()

        #expect(isSignedIn(fixture.model))
        #expect(fixture.model.signOutFailed)

        await fixture.store.fail()
        await fixture.model.signOut()

        #expect(fixture.model.state == .signedOut(nil))
        #expect(await fixture.store.saved == nil)
    }

    /// An expired token finds the refresh token spent; a good one is refused first, as after a revoke.
    @Test(arguments: [-86400.0, 900.0])
    func aRestoredSignInTheServerRefusesSignsOut(expiresIn: TimeInterval) async throws {
        let fixture = try Fixture(saved: try testSignIn(expiresIn: expiresIn))
        defer { fixture.cleanUp() }
        await fixture.drive.answerMe(status: 401)

        await fixture.model.restore()

        try await eventually { fixture.model.state == .signedOut(.drive(.unauthenticated)) }
        #expect(await fixture.store.saved == nil)
    }

    @Test(arguments: [0, 500, 429])
    func aRestoredSignInSurvivesAServerThatCannotTell(status: Int) async throws {
        let saved = try testSignIn()
        let fixture = try Fixture(saved: saved)
        defer { fixture.cleanUp() }
        if status == 0 {
            await fixture.drive.fail(with: .notConnectedToInternet)
        } else {
            await fixture.drive.answerMe(status: status)
        }

        await fixture.model.restore()
        await fixture.model.serverCheck?.value

        #expect(isSignedIn(fixture.model))
        #expect(await fixture.store.saved == saved)
    }
}
