import Foundation
import HTTPTypes
import OpenAPIRuntime
import Testing

@testable import TarnFSKit

private let problem = #"{"code":"x","detail":"x","status":401,"title":"x","type":"x"}"#

@Test(
    arguments: [
        (401, "application/problem+json", problem, TarnFSError.unauthenticated),
        (401, "text/html", "<html>", .unauthenticated),
        (429, "text/html", "<html>", .rateLimited(retryAfter: 7)),
        (500, "text/html", "<html>", .serverFailed),
        (503, "text/html", "<html>", .serverFailed),
        (404, "text/html", "<html>", .unexpectedAnswer),
        (200, "text/html", "<html>", .unexpectedAnswer),
        (200, "application/json", "{}", .unexpectedAnswer),
    ]
)
func meMapsAnswersToErrors(status: Int, type: String, body: String, expected: TarnFSError) async throws {
    let transport = StubTransport { _ in
        StubTransport.Answer(status: status, body: body, contentType: type, retryAfter: 7)
    }

    await #expect(throws: expected) { try await makeStubAPI(transport).me() }
}

@Test func meMapsTransportFailures() async throws {
    let unreachable = StubTransport { _ in throw URLError(.cannotConnectToHost) }
    let cancelled = StubTransport { _ in throw URLError(.cancelled) }

    await #expect(throws: TarnFSError.serverUnreachable) { try await makeStubAPI(unreachable).me() }
    await #expect(throws: CancellationError.self) { try await makeStubAPI(cancelled).me() }
}

@Test(
    arguments: [
        URLError.Code.secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
        .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
        .clientCertificateRequired,
    ]
)
func certificateProblemsHaveTheirOwnError(code: URLError.Code) async throws {
    let transport = StubTransport { _ in throw URLError(code) }

    await #expect(throws: TarnFSError.untrustedCertificate) { try await makeStubAPI(transport).me() }
}

private func makeStubAPI(_ transport: StubTransport) throws -> DriveAPI {
    DriveAPI(serverURL: try #require(URL(string: "https://drive.example")), transport: transport) { "t" }
}
