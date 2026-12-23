import Foundation
import Testing

@testable import TarnFSKit

@Test(arguments: [301, 302, 303, 307, 308])
func aRedirectIsNotFollowed(status: Int) async throws {
    let server = try RedirectingServer(status: status)
    defer { server.stop() }
    let url = try #require(URL(string: "http://127.0.0.1:\(server.port)"))

    // Both a request with the token in a header and one with it in the body.
    await #expect(throws: TarnFSError.unexpectedAnswer) {
        try await DriveAPI(serverURL: url) { "secret-access" }.me()
    }
    let tokens = TokenService(
        server: try ServerAddress(url.absoluteString), transport: DriveTransport.shared, now: { Date() })
    await #expect(throws: TarnFSError.unexpectedAnswer) {
        try await tokens.refresh("secret-refresh")
    }

    #expect(server.requests.map(\.line) == ["GET /api/v1/auth/me HTTP/1.1", "POST /api/v1/oauth/token HTTP/1.1"])
    #expect(server.requests.first?.authorization == "Bearer secret-access")
}

@Test func theSessionKeepsNothing() {
    let configuration = DriveTransport.make().configuration.session.configuration
    #expect(configuration.httpCookieStorage == nil)
    #expect(!configuration.httpShouldSetCookies)
    #expect(configuration.urlCache == nil)
    #expect(configuration.urlCredentialStorage == nil)
}
