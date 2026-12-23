import Foundation
import Testing

@testable import TarnFSKit

private let userID = "0b9f2c1e-5a7d-4c3b-9e8f-1a2b3c4d5e6f"
private let deviceID = "7c6d5e4f-3a2b-4c1d-8e9f-0a1b2c3d4e5f"

private func meJSON(deviceID: String?, createdAt: String = "2026-01-02T03:04:05Z") -> String {
    """
    {
      "auth_method": "device",
      "device_id": \(deviceID.map { "\"\($0)\"" } ?? "null"),
      "totp_enabled": false,
      "user": {
        "id": "\(userID)",
        "kind": "person",
        "username": "ada",
        "display_name": "Ada",
        "is_admin": false,
        "created_at": "\(createdAt)",
        "disabled_at": null
      }
    }
    """
}

private func makeAPI(
    _ transport: FakeTransport,
    server: String = "https://drive.example",
    accessToken: @escaping DriveAPI.AccessTokenProvider = { "test-token" }
) throws -> DriveAPI {
    DriveAPI(serverURL: try #require(URL(string: server)), transport: transport, accessToken: accessToken)
}

@Test func meSendsTheBearerTokenAndDecodesTheCaller() async throws {
    let transport = FakeTransport(responseJSON: meJSON(deviceID: deviceID))

    let me = try await makeAPI(transport).me()

    #expect(me == DriveAPI.Me(userID: userID, username: "ada", deviceID: deviceID))
    let sent = try #require(await transport.sent.first)
    #expect(sent.request.method == .get)
    #expect(sent.request.path == "/auth/me")
    #expect(sent.request.headerFields[.authorization] == "Bearer test-token")
    #expect(sent.body.isEmpty)
}

@Test func meWithoutADevice() async throws {
    let transport = FakeTransport(responseJSON: meJSON(deviceID: nil))

    let me = try await makeAPI(transport).me()

    #expect(me.deviceID == nil)
}

@Test func tokenSendsAFormAndNoAuthorization() async throws {
    let transport = FakeTransport(
        responseJSON: """
            {"access_token": "a", "token_type": "Bearer", "expires_in": 900, "refresh_token": "r2"}
            """
    )
    let api = try makeAPI(transport) {
        Issue.record("the token request must not ask for an access token")
        return "unused"
    }

    let response = try await api.client.token(
        body: .urlEncodedForm(.init(clientId: "tarnfs-mac", grantType: "refresh_token", refreshToken: "r1"))
    ).ok.body.json

    #expect(response.accessToken == "a")
    #expect(response.refreshToken == "r2")
    let sent = try #require(await transport.sent.first)
    #expect(sent.request.method == .post)
    #expect(sent.request.path == "/oauth/token")
    #expect(sent.request.headerFields[.authorization] == nil)
    #expect(sent.request.headerFields[.contentType]?.hasPrefix("application/x-www-form-urlencoded") == true)
    let fields = Set(sent.body.split(separator: "&"))
    #expect(fields == ["client_id=tarnfs-mac", "grant_type=refresh_token", "refresh_token=r1"])
}

@Test(
    arguments: [
        ("2026-01-02T03:04:05Z", 0.0),
        ("2026-01-02T03:04:05+00:00", 0.0),
        ("2026-01-02T03:04:05.250Z", 0.25),
        ("2026-01-02T03:04:05.250123Z", 0.25),
        ("2026-01-02T03:04:05.250123+00:00", 0.25),
    ]
)
func datesDecodeWithAndWithoutFractions(text: String, fraction: Double) async throws {
    let transport = FakeTransport(responseJSON: meJSON(deviceID: nil, createdAt: text))

    let me = try await makeAPI(transport).client.me().ok.body.json

    // 2026-01-02T03:04:05Z. The formatter keeps milliseconds.
    let expected = 1_767_323_045 + fraction
    #expect(abs(me.user.createdAt.timeIntervalSince1970 - expected) < 0.001)
}

@Test(
    arguments: [
        ("https://drive.example", "https://drive.example/api/v1"),
        ("https://drive.example/", "https://drive.example/api/v1"),
        ("http://127.0.0.1:8080/files", "http://127.0.0.1:8080/files/api/v1"),
        ("https://drive.example/files/", "https://drive.example/files/api/v1"),
    ]
)
func apiPathIsAppendedToTheServerURL(server: String, base: String) async throws {
    let transport = FakeTransport(responseJSON: meJSON(deviceID: nil))

    _ = try await makeAPI(transport, server: server).me()

    let sent = try #require(await transport.sent.first)
    #expect(sent.baseURL.absoluteString == base)
}
