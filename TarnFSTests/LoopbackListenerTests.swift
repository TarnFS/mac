import Foundation
import TarnFSKit
import Testing

@testable import TarnFS

/// A listener that is waiting for the answer to a request.
private struct Waiting {
    let listener: LoopbackListener
    let state: String
    let code: Task<String, any Error>

    init(waitLimit: Duration = .seconds(60), readLimit: Duration = .seconds(5)) async throws {
        let listener = try await LoopbackListener.start(waitLimit: waitLimit, readLimit: readLimit)
        let request = SignInRequest(server: try ServerAddress("drive.example"), loopbackPort: listener.port)
        let query = URLComponents(url: request.approveURL, resolvingAgainstBaseURL: false)?.queryItems
        state = try #require(query?.first { $0.name == "state" }?.value)
        self.listener = listener
        code = Task { try await listener.code(for: request) }
    }

    /// What the listener answers to a request line.
    func answer(to line: String) async throws -> String {
        let socket = try #require(TestSocket(port: listener.port))
        defer { socket.close() }
        socket.write("\(line)\r\nHost: 127.0.0.1\r\n\r\n")
        return try #require(await socket.readToEnd())
    }

    func callback(_ parameters: String, issuer: String? = "https://drive.example") async throws -> String {
        let iss = issuer.map { "&iss=\($0)" } ?? ""
        return try await answer(to: "GET /callback?\(parameters)&state=\(state)\(iss) HTTP/1.1")
    }
}

@Suite struct LoopbackListenerTests {
    @Test func theCallbackGivesTheCodeAndClosesThePort() async throws {
        let waiting = try await Waiting()

        let answer = try await waiting.callback("code=secret-code")

        #expect(try await waiting.code.value == "secret-code")
        // The code is not exchanged yet, so the page does not claim to be signed in.
        #expect(answer.contains("<h1>Approved</h1><p>Go back to TarnFS to finish.</p>"))
        #expect(answer.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(answer.contains("\r\nContent-Type: text/html; charset=utf-8\r\n"))
        #expect(answer.contains("\r\nCache-Control: no-store\r\n"))
        #expect(answer.contains("\r\nConnection: close\r\n"))
        let parts = answer.components(separatedBy: "\r\n\r\n")
        #expect(parts.count == 2)
        #expect(answer.contains("\r\nContent-Length: \(parts.last?.utf8.count ?? -1)\r\n"))
        #expect(!answer.contains("secret-code"))
        #expect(!answer.contains(waiting.state))
        #expect(TestSocket(port: waiting.listener.port) == nil)
    }

    @Test func aDeniedSignInEndsTheWait() async throws {
        let waiting = try await Waiting()

        let answer = try await waiting.callback("error=access_denied")

        #expect(answer.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(!answer.contains("access_denied"))
        await #expect(throws: SignInListenerError.denied) { try await waiting.code.value }
    }

    @Test(arguments: [
        (String?.some("https://evil.example"), SignInListenerError.otherIssuer),
        (nil, .noIssuer),
    ])
    func aCodeFromAnotherIssuerEndsTheWait(issuer: String?, failure: SignInListenerError) async throws {
        let waiting = try await Waiting()

        let answer = try await waiting.callback("code=secret-code", issuer: issuer)

        #expect(answer.contains("Sign-in did not work"))
        #expect(!answer.contains("evil"))
        await #expect(throws: failure) { try await waiting.code.value }
    }

    @Test func otherRequestsAreAnsweredAndTheWaitGoesOn() async throws {
        let waiting = try await Waiting()

        #expect(try await waiting.answer(to: "GET /favicon.ico HTTP/1.1").hasPrefix("HTTP/1.1 404 "))
        let wrongState = try await waiting.answer(to: "GET /callback?code=evil&state=wrong HTTP/1.1")
        #expect(wrongState.hasPrefix("HTTP/1.1 400 "))
        #expect(!wrongState.contains("evil"))
        #expect(try await waiting.answer(to: "POST /callback HTTP/1.1").hasPrefix("HTTP/1.1 400 "))

        _ = try await waiting.callback("code=good")
        #expect(try await waiting.code.value == "good")
    }

    @Test func aSilentConnectionDoesNotBlockTheCallback() async throws {
        // A read limit longer than the test reads, so only concurrency can pass it.
        let waiting = try await Waiting(readLimit: .seconds(60))
        let silent = try #require(TestSocket(port: waiting.listener.port))
        defer { silent.close() }

        _ = try await waiting.callback("code=abc")

        #expect(try await waiting.code.value == "abc")
        // It is closed with the listener.
        #expect(await silent.readToEnd() == "")
    }

    @Test func aSilentConnectionIsDroppedAfterTheReadLimit() async throws {
        let waiting = try await Waiting(readLimit: .milliseconds(200))
        let silent = try #require(TestSocket(port: waiting.listener.port))
        defer { silent.close() }

        #expect(await silent.readToEnd() == "")

        _ = try await waiting.callback("code=abc")
        #expect(try await waiting.code.value == "abc")
    }

    @Test func theOldestConnectionIsDroppedForOneMoreThanTheLimit() async throws {
        let waiting = try await Waiting(readLimit: .seconds(60))
        var sockets: [TestSocket] = []
        defer {
            for socket in sockets {
                socket.close()
            }
        }
        for _ in 0...LoopbackListener.maxConnections {
            sockets.append(try #require(TestSocket(port: waiting.listener.port)))
        }

        // Closed well before the read limit, which `readToEnd` would not wait for.
        #expect(await sockets[0].readToEnd() == "")
        #expect(sockets.dropFirst().allSatisfy { $0.isOpen() })

        _ = try await waiting.callback("code=abc")
        #expect(try await waiting.code.value == "abc")
    }

    @Test func anEndlessRequestLineIsDropped() async throws {
        let waiting = try await Waiting(readLimit: .seconds(60))
        let socket = try #require(TestSocket(port: waiting.listener.port))
        defer { socket.close() }

        socket.write("GET /" + String(repeating: "a", count: LoopbackListener.maxRequestHead))

        #expect(await socket.readToEnd() == "")
        _ = try await waiting.callback("code=abc")
        #expect(try await waiting.code.value == "abc")
    }

    @Test func theWaitEndsAfterItsLimit() async throws {
        let waiting = try await Waiting(waitLimit: .milliseconds(200))

        await #expect(throws: SignInListenerError.timedOut) { try await waiting.code.value }
        #expect(TestSocket(port: waiting.listener.port) == nil)
    }

    @Test func cancellingFreesThePort() async throws {
        let waiting = try await Waiting()
        try await Task.sleep(for: .milliseconds(100))

        waiting.code.cancel()

        await #expect(throws: CancellationError.self) { try await waiting.code.value }
        #expect(TestSocket(port: waiting.listener.port) == nil)
    }

    @Test(.enabled(if: TestSocket.networkAddress() != nil))
    func theListenerIsOnlyOnLoopback() async throws {
        let waiting = try await Waiting()
        let address = try #require(TestSocket.networkAddress())

        #expect(TestSocket(port: waiting.listener.port, host: address) == nil)

        waiting.code.cancel()
    }
}
