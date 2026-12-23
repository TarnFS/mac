import Foundation
import Testing

@testable import TarnFSKit

private func makeRequest() throws -> SignInRequest {
    SignInRequest(
        server: try ServerAddress("drive.example/files"), loopbackPort: 5000,
        pkce: PKCE(verifier: "secret-verifier", state: "secret-state"))
}

@Test func signingInExchangesTheCodeAndSaves() async throws {
    let clock = TestClock()
    let store = MemoryStore()
    let transport = StubTransport { $0.operationID == "token" ? tokenAnswer(1) : meAnswer() }

    let session = try await SignIn.complete(
        makeRequest(), code: "secret-code", store: store, transport: transport, now: { clock.now })

    let requests = await transport.requests
    #expect(requests.map(\.operationID) == ["token", "me"])
    #expect(requests[0].authorization == nil)
    #expect(
        requests[0].form == [
            "client_id": "tarnfs-mac", "grant_type": "authorization_code", "code": "secret-code",
            "code_verifier": "secret-verifier", "redirect_uri": "http://127.0.0.1:5000/callback",
        ])
    #expect(requests[1].authorization == "Bearer secret-access-1")
    let saved = try #require(await store.saved)
    #expect(
        saved
            == SavedSignIn(
                server: try ServerAddress("drive.example/files"), accessToken: "secret-access-1",
                expiresAt: clock.now.addingTimeInterval(900), refreshToken: "secret-refresh-1", username: "ada",
                deviceID: testDeviceID))
    #expect(session.username == "ada")
    #expect(try await session.accessToken() == "secret-access-1")
}

@Test(
    arguments: [
        (oauthError("invalid_grant"), meAnswer(), TarnFSError.signInDenied(reason: "invalid_grant")),
        (tokenAnswer(1, type: "mac"), meAnswer(), .unexpectedAnswer),
        (.init(status: 404, body: "<html>", contentType: "text/html"), meAnswer(), .unexpectedAnswer),
        (.init(body: "<html>", contentType: "text/html"), meAnswer(), .unexpectedAnswer),
        (problemAnswer(429, retryAfter: 5), meAnswer(), .rateLimited(retryAfter: 5)),
        (tokenAnswer(1), meAnswer(deviceID: nil), .unexpectedAnswer),
        (tokenAnswer(1), problemAnswer(401), .unauthenticated),
    ]
)
func failedSignInsSaveNothing(
    token: StubTransport.Answer, me: StubTransport.Answer, expected: TarnFSError
) async throws {
    let store = MemoryStore()
    let transport = StubTransport { $0.operationID == "token" ? token : me }

    await #expect(throws: expected) {
        try await SignIn.complete(makeRequest(), code: "c", store: store, transport: transport)
    }
    #expect(await store.saveAttempts == 0)
}

@Test func aSignInThatCannotBeSavedFails() async throws {
    let store = MemoryStore()
    await store.fail(saving: true)
    let transport = StubTransport { $0.operationID == "token" ? tokenAnswer(1) : meAnswer() }

    await #expect(throws: TarnFSError.storage) {
        try await SignIn.complete(makeRequest(), code: "c", store: store, transport: transport)
    }
}

@Test func errorsDoNotCarryTheSecrets() async throws {
    let transport = StubTransport { _ in throw URLError(.cannotConnectToHost) }

    do {
        _ = try await SignIn.complete(makeRequest(), code: "secret-code", store: MemoryStore(), transport: transport)
        Issue.record("expected an error")
    } catch {
        var dumped = ""
        dump(error, to: &dumped)
        #expect(!"\(error) \(String(reflecting: error)) \(dumped)".contains("secret"))
    }
}

@Test func aSignInThatCannotBeSavedRevokesTheDevice() async throws {
    let store = MemoryStore()
    await store.fail(saving: true)
    let transport = StubTransport { request in
        switch request.operationID {
        case "token": tokenAnswer(1)
        case "me": meAnswer()
        default: .init(status: 204)
        }
    }

    await #expect(throws: TarnFSError.storage) {
        try await SignIn.complete(makeRequest(), code: "c", store: store, transport: transport)
    }

    let revoke = try #require(await transport.requests(to: "revoke_device").first)
    #expect(revoke.path == "/auth/devices/\(testDeviceID)")
    #expect(revoke.authorization == "Bearer secret-access-1")
}

@Test func aSignInCancelledAfterTheExchangeRevokesAndSavesNothing() async throws {
    let gate = Gate()
    let store = MemoryStore()
    let transport = StubTransport { request in
        switch request.operationID {
        case "token": return tokenAnswer(1)
        case "me":
            await gate.pass()
            return meAnswer()
        default: return .init(status: 204)
        }
    }
    let attempt = Task {
        try await SignIn.complete(makeRequest(), code: "c", store: store, transport: transport)
    }
    await gate.waitForArrival()
    attempt.cancel()
    await gate.open()

    await #expect(throws: CancellationError.self) { try await attempt.value }
    #expect(await store.saveAttempts == 0)
    #expect(await transport.requests(to: "revoke_device").count == 1)
}

@Test func aFailedSignInDoesNotWaitForAHangingRevoke() async throws {
    let gate = Gate()
    let store = MemoryStore()
    await store.fail(saving: true)
    let transport = StubTransport { request in
        switch request.operationID {
        case "token": return tokenAnswer(1)
        case "me": return meAnswer()
        default:
            await gate.pass()
            return .init(status: 204)
        }
    }

    await #expect(throws: TarnFSError.storage) {
        try await SignIn.complete(
            makeRequest(), code: "c", store: store, transport: transport, revokeLimit: .milliseconds(100))
    }
    await gate.open()
}
