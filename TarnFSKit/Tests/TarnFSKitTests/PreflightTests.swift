import Foundation
import Synchronization
import Testing

@testable import TarnFSKit

/// A `Mutex` cannot be captured by the handler on its own.
private final class Counter: Sendable {
    let value: Mutex<Int>

    init(_ value: Int) {
        self.value = Mutex(value)
    }
}

/// Answers like a server that needs `failures` attempts before it can be reached.
private final class SlowToAppear: Sendable {
    let transport: StubTransport

    init(failures: Int, then answer: StubTransport.Answer = problemAnswer(401)) {
        let left = Counter(failures)
        transport = StubTransport { _ in
            let fails = left.value.withLock { left in
                defer { left -= 1 }
                return left > 0
            }
            if fails { throw URLError(.notConnectedToInternet) }
            return answer
        }
    }

    var attempts: Int {
        get async { await transport.requests.count }
    }
}

private let quick = Preflight.Retry(interval: .milliseconds(10), limit: .seconds(10))

@Test func a401MeansThereIsADrive() async throws {
    let transport = StubTransport { _ in problemAnswer(401) }

    try await Preflight.check(try ServerAddress("drive.example/files"), transport: transport, retry: quick)

    let request = try #require(await transport.requests.first)
    #expect(request.operationID == "me")
    #expect(request.authorization == nil)
    #expect(await transport.requests.count == 1)
}

@Test(
    arguments: [
        (meAnswer(), TarnFSError.unexpectedAnswer),
        (.init(status: 404, body: "<html>", contentType: "text/html"), .unexpectedAnswer),
        (.init(status: 302), .unexpectedAnswer),
        (problemAnswer(429, retryAfter: 5), .rateLimited(retryAfter: 5)),
        (.init(status: 502, body: "<html>", contentType: "text/html"), .serverUnreachable),
    ]
)
func anyOtherAnswerIsItsError(answer: StubTransport.Answer, expected: TarnFSError) async throws {
    let transport = StubTransport { _ in answer }
    // No time for retries, which only an unreachable server gets anyway.
    let retry = Preflight.Retry(interval: .milliseconds(10), limit: .zero)

    await #expect(throws: expected) {
        try await Preflight.check(try ServerAddress("drive.example"), transport: transport, retry: retry)
    }
    #expect(await transport.requests.count == 1)
}

@Test(arguments: ["http://nas.local", "https://192.168.1.2", "localhost:8080"])
func aLocalServerIsAskedAgainUntilItAnswers(address: String) async throws {
    let server = SlowToAppear(failures: 2)

    try await Preflight.check(try ServerAddress(address), transport: server.transport, retry: quick)

    #expect(await server.attempts == 3)
}

@Test func aLocalServerIsGivenUpAfterTheLimit() async throws {
    let server = SlowToAppear(failures: .max)
    let retry = Preflight.Retry(interval: .milliseconds(20), limit: .milliseconds(200))

    await #expect(throws: TarnFSError.serverUnreachable) {
        try await Preflight.check(try ServerAddress("nas.local"), transport: server.transport, retry: retry)
    }
    #expect(await server.attempts > 1)
    #expect(await server.attempts <= 10)
}

@Test func aServerElsewhereIsAskedOnce() async throws {
    let server = SlowToAppear(failures: 1)

    await #expect(throws: TarnFSError.serverUnreachable) {
        try await Preflight.check(try ServerAddress("drive.example"), transport: server.transport, retry: quick)
    }
    #expect(await server.attempts == 1)
}

@Test func theRetriesCanBeCancelled() async throws {
    let server = SlowToAppear(failures: .max)
    let check = Task {
        try await Preflight.check(
            try ServerAddress("nas.local"), transport: server.transport,
            retry: .init(interval: .seconds(60), limit: .seconds(600)))
    }
    while await server.attempts == 0 {
        try await Task.sleep(for: .milliseconds(10))
    }

    check.cancel()

    await #expect(throws: CancellationError.self) { try await check.value }
}
