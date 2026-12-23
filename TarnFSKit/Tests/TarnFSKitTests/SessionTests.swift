import Foundation
import OpenAPIRuntime
import Testing

@testable import TarnFSKit

private struct Fixture {
    let clock = TestClock()
    let store: MemoryStore
    let transport: StubTransport
    let session: Session

    init(
        expiresIn: TimeInterval,
        handler: @escaping @Sendable (StubTransport.Request) async throws -> StubTransport.Answer
    ) throws {
        let signIn = try testSignIn(expiresIn: expiresIn, clock: clock)
        store = MemoryStore(signIn)
        transport = StubTransport(handler: handler)
        session = Session(signIn: signIn, store: store, transport: transport, now: { [clock] in clock.now })
    }

    var refreshes: [StubTransport.Request] {
        get async { await transport.requests(to: "token") }
    }
}

/// Gives already started tasks time to reach the session while a request is held at a gate. The tests stay
/// correct if one is late; they only check less then.
private func letOthersQueue() async throws {
    try await Task.sleep(for: .milliseconds(100))
}

@Test func aTokenWithTimeLeftIsUsedAsItIs() async throws {
    let fixture = try Fixture(expiresIn: 61) { _ in tokenAnswer(2) }

    #expect(try await fixture.session.accessToken() == "secret-access-1")
    #expect(await fixture.transport.requests.isEmpty)
}

@Test(arguments: [60.0, 1.0, -100.0])
func aTokenAboutToExpireIsRefreshed(left: TimeInterval) async throws {
    let fixture = try Fixture(expiresIn: left) { _ in tokenAnswer(2, type: "bearer") }

    #expect(try await fixture.session.accessToken() == "secret-access-2")

    let request = try #require(await fixture.refreshes.first)
    #expect(request.authorization == nil)
    #expect(
        request.form == [
            "client_id": "tarnfs-mac", "grant_type": "refresh_token", "refresh_token": "secret-refresh-1",
        ])
    let saved = try #require(await fixture.store.saved)
    #expect(saved.accessToken == "secret-access-2")
    #expect(saved.refreshToken == "secret-refresh-2")
    #expect(saved.expiresAt == fixture.clock.now.addingTimeInterval(900))
}

@Test func concurrentCallersShareOneRefresh() async throws {
    let gate = Gate()
    let fixture = try Fixture(expiresIn: 0) { _ in
        await gate.pass()
        return tokenAnswer(2)
    }

    let tokens = try await withThrowingTaskGroup(of: String.self) { group in
        for _ in 0..<20 {
            group.addTask { try await fixture.session.accessToken() }
        }
        await gate.waitForArrival()
        try await letOthersQueue()
        await gate.open()
        return try await group.reduce(into: []) { $0.append($1) }
    }

    #expect(tokens == Array(repeating: "secret-access-2", count: 20))
    #expect(await fixture.refreshes.count == 1)
}

@Test func aCancelledCallerDoesNotBreakTheRefresh() async throws {
    let gate = Gate()
    let fixture = try Fixture(expiresIn: 0) { _ in
        await gate.pass()
        try Task.checkCancellation()
        return tokenAnswer(2)
    }
    let first = Task { try await fixture.session.accessToken() }
    await gate.waitForArrival()
    let second = Task { try await fixture.session.accessToken() }

    try await letOthersQueue()
    first.cancel()
    await gate.open()

    #expect(try await second.value == "secret-access-2")
    _ = await first.result
    #expect(await fixture.store.saved?.refreshToken == "secret-refresh-2")
    #expect(await fixture.refreshes.count == 1)
}

@Test func aFailedSaveKeepsTheNewPairAndIsRetried() async throws {
    let fixture = try Fixture(expiresIn: 0) { request in
        request.form["refresh_token"] == "secret-refresh-1" ? tokenAnswer(2) : tokenAnswer(3)
    }
    await fixture.store.fail(saving: true)

    #expect(try await fixture.session.accessToken() == "secret-access-2")
    #expect(await fixture.store.saved?.refreshToken == "secret-refresh-1")

    // Still failing: the next access tries again and hands out the new token.
    #expect(try await fixture.session.accessToken() == "secret-access-2")
    #expect(await fixture.store.saveAttempts == 2)

    await fixture.store.fail()
    #expect(try await fixture.session.accessToken() == "secret-access-2")
    #expect(await fixture.store.saved?.refreshToken == "secret-refresh-2")
    #expect(await fixture.store.saveAttempts == 3)

    // Saved now, so nothing more to write.
    _ = try await fixture.session.accessToken()
    #expect(await fixture.store.saveAttempts == 3)
    #expect(await fixture.refreshes.count == 1)
}

@Test func theNextRefreshUsesTheUnsavedToken() async throws {
    let fixture = try Fixture(expiresIn: 0) { request in
        request.form["refresh_token"] == "secret-refresh-1" ? tokenAnswer(2) : tokenAnswer(3)
    }
    await fixture.store.fail(saving: true)
    _ = try await fixture.session.accessToken()
    fixture.clock.advance(900)

    #expect(try await fixture.session.accessToken() == "secret-access-3")

    #expect(await fixture.refreshes.map { $0.form["refresh_token"] } == ["secret-refresh-1", "secret-refresh-2"])
}

@Test func a401RefreshesAndRetriesOnce() async throws {
    let fixture = try Fixture(expiresIn: 900) { request in
        if request.operationID == "token" { return tokenAnswer(2) }
        return request.authorization == "Bearer secret-access-2" ? meAnswer() : problemAnswer(401)
    }

    #expect(try await fixture.session.api.me().username == "ada")

    #expect(await fixture.transport.requests.map(\.operationID) == ["me", "token", "me"])
}

@Test func aSecond401IsNotRetried() async throws {
    let fixture = try Fixture(expiresIn: 900) { request in
        request.operationID == "token" ? tokenAnswer(2) : problemAnswer(401)
    }

    await #expect(throws: TarnFSError.unauthenticated) { try await fixture.session.api.me() }

    #expect(await fixture.transport.requests.map(\.operationID) == ["me", "token", "me"])
}

@Test func concurrent401sRefreshOnce() async throws {
    let fixture = try Fixture(expiresIn: 900) { request in
        if request.operationID == "token" { return tokenAnswer(2) }
        return request.authorization == "Bearer secret-access-2" ? meAnswer() : problemAnswer(401)
    }

    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<20 {
            group.addTask { _ = try await fixture.session.api.me() }
        }
        try await group.waitForAll()
    }

    #expect(await fixture.refreshes.count == 1)
}

@Test func aTokenThatWasAlreadyReplacedIsNotRefreshedAgain() async throws {
    let fixture = try Fixture(expiresIn: 900) { _ in tokenAnswer(2) }

    #expect(try await fixture.session.accessToken(replacing: "older") == "secret-access-1")
    #expect(await fixture.transport.requests.isEmpty)
}

@Test(arguments: [(IterationBehavior.single, 1), (.multiple, 2)])
func onlyRepeatableBodiesAreSentAgain(behavior: IterationBehavior, sends: Int) async throws {
    let fixture = try Fixture(expiresIn: 900) { _ in tokenAnswer(2) }
    let middleware = BearerAuthMiddleware(
        accessToken: { "old" }, replaceToken: { _ in "new" })
    let body = HTTPBody(
        AsyncStream<ArraySlice<UInt8>> { $0.finish() }, length: .unknown, iterationBehavior: behavior)
    let count = Counter()

    _ = try await middleware.intercept(
        .init(method: .put, scheme: nil, authority: nil, path: "/x"), body: body,
        baseURL: fixture.session.server.url, operationID: "upload"
    ) { _, _, _ in
        await count.increment()
        return (.init(status: .unauthorized), nil)
    }

    #expect(await count.value == sends)
}

private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

@Test func invalidGrantSignsOut() async throws {
    let fixture = try Fixture(expiresIn: 0) { _ in oauthError("invalid_grant") }
    var states = await fixture.session.states().makeAsyncIterator()
    #expect(await states.next() == .signedIn)

    await #expect(throws: TarnFSError.unauthenticated) { try await fixture.session.accessToken() }

    #expect(await states.next() == .signedOut)
    #expect(await states.next() == nil)
    #expect(await fixture.store.saved == nil)
    await #expect(throws: TarnFSError.unauthenticated) { try await fixture.session.accessToken() }
    #expect(await fixture.refreshes.count == 1)
    var late = await fixture.session.states().makeAsyncIterator()
    #expect(await late.next() == .signedOut)
}

enum RefreshFailure: CaseIterable {
    case serverError, htmlServerError, badGateway, rateLimited, htmlRateLimited, offline, otherOAuthError
    case unauthorized, notBearerBody, badCertificate

    var expected: TarnFSError {
        switch self {
        case .serverError, .htmlServerError, .badGateway: .serverFailed
        case .offline: .serverUnreachable
        case .badCertificate: .untrustedCertificate
        case .rateLimited: .rateLimited(retryAfter: 30)
        case .htmlRateLimited: .rateLimited(retryAfter: nil)
        case .otherOAuthError, .unauthorized, .notBearerBody: .unexpectedAnswer
        }
    }

    func answer() throws -> StubTransport.Answer {
        switch self {
        case .serverError: oauthError("server_error", status: 500)
        case .htmlServerError: .init(status: 500, body: "<html>", contentType: "text/html")
        case .badGateway: .init(status: 502, body: "<html>", contentType: "text/html")
        case .rateLimited: problemAnswer(429, retryAfter: 30)
        case .htmlRateLimited: .init(status: 429, body: "<html>", contentType: "text/html")
        case .offline: throw URLError(.notConnectedToInternet)
        case .otherOAuthError: oauthError("invalid_request")
        case .unauthorized: .init(status: 401)
        case .notBearerBody: .init(body: "{}")
        case .badCertificate: throw URLError(.serverCertificateUntrusted)
        }
    }
}

@Test(arguments: RefreshFailure.allCases)
func otherRefreshFailuresDoNotSignOut(failure: RefreshFailure) async throws {
    let fixture = try Fixture(expiresIn: 0) { _ in try failure.answer() }

    await #expect(throws: failure.expected) { try await fixture.session.accessToken() }

    #expect(await fixture.store.saved?.refreshToken == "secret-refresh-1")
    // Still signed in: the next call asks the server again.
    await #expect(throws: failure.expected) { try await fixture.session.accessToken() }
    #expect(await fixture.refreshes.count == 2)
}

@Test func aTokenOfAnotherTypeIsNotUsedButItsRefreshTokenIsKept() async throws {
    let fixture = try Fixture(expiresIn: 0) { _ in tokenAnswer(2, type: "mac") }

    await #expect(throws: TarnFSError.unexpectedAnswer) { try await fixture.session.accessToken() }

    #expect(await fixture.store.saved?.refreshToken == "secret-refresh-2")
}

@Test func signOutRevokesTheDeviceAndDeletes() async throws {
    let fixture = try Fixture(expiresIn: 900) { _ in .init(status: 204) }

    #expect(try await fixture.session.signOut())

    let request = try #require(await fixture.transport.requests.first)
    #expect(request.operationID == "revoke_device")
    #expect(request.path == "/auth/devices/\(testDeviceID)")
    #expect(request.authorization == "Bearer secret-access-1")
    #expect(await fixture.store.saved == nil)
    await #expect(throws: TarnFSError.unauthenticated) { try await fixture.session.accessToken() }
}

@Test(arguments: [0, 404, 500, 401])
func signOutDeletesEvenWhenTheRevokeFails(status: Int) async throws {
    let fixture = try Fixture(expiresIn: 900) { request in
        if status == 0 { throw URLError(.cannotConnectToHost) }
        return request.operationID == "token" ? oauthError("invalid_grant") : problemAnswer(status)
    }

    // A device the server does not know is as good as revoked.
    #expect(try await fixture.session.signOut() == (status == 404))

    #expect(await fixture.store.saved == nil)
}

@Test func signOutReportsAFailedDeleteAndCanBeRepeated() async throws {
    let fixture = try Fixture(expiresIn: 900) { _ in .init(status: 204) }
    await fixture.store.fail(deleting: true)

    await #expect(throws: TarnFSError.storage) { try await fixture.session.signOut() }
    await #expect(throws: TarnFSError.unauthenticated) { try await fixture.session.accessToken() }

    await fixture.store.fail()
    try await fixture.session.signOut()
    #expect(await fixture.store.saved == nil)
}

@Test func aFailedRevokeIsStillReportedWhenTheDeleteIsRepeated() async throws {
    let fixture = try Fixture(expiresIn: 900) { _ in problemAnswer(500) }
    await fixture.store.fail(deleting: true)
    await #expect(throws: TarnFSError.storage) { try await fixture.session.signOut() }

    await fixture.store.fail()

    #expect(try await fixture.session.signOut() == false)
}

@Test func signingOutDuringARefreshLeavesNothingSaved() async throws {
    let gate = Gate()
    let fixture = try Fixture(expiresIn: 900) { request in
        if request.operationID == "token" {
            await gate.pass()
            return tokenAnswer(2)
        }
        return .init(status: 204)
    }
    let refresh = Task { try await fixture.session.accessToken(replacing: "secret-access-1") }
    await gate.waitForArrival()
    let signOut = Task { try await fixture.session.signOut() }
    try await letOthersQueue()
    await gate.open()

    _ = try await signOut.value
    _ = await refresh.result

    #expect(await fixture.store.saved == nil)
    await #expect(throws: TarnFSError.unauthenticated) { try await fixture.session.accessToken() }
}

@Test func savedSignInsAndSessionsAreNotPrinted() async throws {
    let fixture = try Fixture(expiresIn: 900) { _ in tokenAnswer(2) }
    let signIn = try #require(await fixture.store.saved)
    let grant = TokenGrant(
        accessToken: "secret-a", refreshToken: "secret-r", expiresAt: fixture.clock.now, isBearer: true)

    for value: Any in [signIn, grant, fixture.session, [signIn], Optional(signIn) as Any] {
        var dumped = ""
        dump(value, to: &dumped)
        #expect(!"\(value) \(String(reflecting: value)) \(dumped)".contains("secret"))
    }
}

@Test func signOutGivesUpOnARevokeThatHangs() async throws {
    let gate = Gate()
    let clock = TestClock()
    let signIn = try testSignIn(expiresIn: 900, clock: clock)
    let store = MemoryStore(signIn)
    // The gate ignores cancellation, like a request that will not stop.
    let transport = StubTransport { _ in
        await gate.pass()
        return .init(status: 204)
    }
    let session = Session(
        signIn: signIn, store: store, transport: transport, now: { clock.now }, revokeLimit: .milliseconds(100))

    #expect(try await session.signOut() == false)

    #expect(await store.saved == nil)
    #expect(await transport.requests.map(\.operationID) == ["revoke_device"])
    await gate.open()
}

@Test func aRefreshThatOutlastsSignOutBringsNothingBack() async throws {
    let gate = Gate()
    let clock = TestClock()
    let signIn = try testSignIn(expiresIn: 900, clock: clock)
    let store = MemoryStore(signIn)
    let transport = StubTransport { request in
        if request.operationID == "token" {
            await gate.pass()
            return tokenAnswer(2)
        }
        return .init(status: 204)
    }
    // The revoke waits for the refresh for a token, so the limit ends it first.
    let session = Session(
        signIn: signIn, store: store, transport: transport, now: { clock.now }, revokeLimit: .milliseconds(100))
    let refresh = Task { try await session.accessToken(replacing: "secret-access-1") }
    await gate.waitForArrival()

    try await session.signOut()
    #expect(await store.saved == nil)
    await gate.open()

    await #expect(throws: TarnFSError.unauthenticated) { try await refresh.value }
    #expect(await store.saved == nil)
    #expect(await store.saveAttempts == 0)
    await #expect(throws: TarnFSError.unauthenticated) { try await session.accessToken() }
    var states = await session.states().makeAsyncIterator()
    #expect(await states.next() == .signedOut)
}

/// A store whose save waits at a gate, like a Keychain that takes its time.
private actor HangingStore: CredentialStore {
    nonisolated let gate = Gate()
    private(set) var saved: SavedSignIn?

    init(_ saved: SavedSignIn) {
        self.saved = saved
    }

    func load() -> SavedSignIn? {
        saved
    }

    func save(_ signIn: SavedSignIn) async {
        await gate.pass()
        saved = signIn
    }

    func delete() {
        saved = nil
    }
}

@Test func aSaveThatHangsDuringSignOutLeavesNothingSaved() async throws {
    let clock = TestClock()
    let signIn = try testSignIn(expiresIn: 900, clock: clock)
    let store = HangingStore(signIn)
    let transport = StubTransport { $0.operationID == "token" ? tokenAnswer(2) : .init(status: 204) }
    let session = Session(
        signIn: signIn, store: store, transport: transport, now: { clock.now }, revokeLimit: .milliseconds(100))
    var states = await session.states().makeAsyncIterator()
    #expect(await states.next() == .signedIn)
    let refresh = Task { try await session.accessToken(replacing: "secret-access-1") }
    await store.gate.waitForArrival()

    let signOut = Task { try await session.signOut() }
    #expect(await states.next() == .signedOut)
    // Time for a delete that does not wait for the save to get in before it.
    try await Task.sleep(for: .milliseconds(300))
    await store.gate.open()

    _ = try await signOut.value
    _ = await refresh.result
    #expect(await store.saved == nil)
}
