import Foundation
import Synchronization

@testable import TarnFSKit

/// A clock that moves only when told to.
final class TestClock: Sendable {
    private let time = Mutex(Date(timeIntervalSince1970: 1_800_000_000))

    var now: Date { time.withLock { $0 } }

    func advance(_ seconds: TimeInterval) {
        time.withLock { $0 += seconds }
    }
}

/// Holds requests back until opened, and tells when the first one arrived.
actor Gate {
    private var isOpen = false
    private var arrived = false
    private var blocked: [CheckedContinuation<Void, Never>] = []
    private var watchers: [CheckedContinuation<Void, Never>] = []

    func pass() async {
        arrived = true
        for watcher in watchers {
            watcher.resume()
        }
        watchers = []
        if !isOpen {
            await withCheckedContinuation { blocked.append($0) }
        }
    }

    func waitForArrival() async {
        if !arrived {
            await withCheckedContinuation { watchers.append($0) }
        }
    }

    func open() {
        isOpen = true
        for waiting in blocked {
            waiting.resume()
        }
        blocked = []
    }
}

let testDeviceID = "7c6d5e4f-3a2b-4c1d-8e9f-0a1b2c3d4e5f"

func testSignIn(expiresIn: TimeInterval, clock: TestClock) throws -> SavedSignIn {
    SavedSignIn(
        server: try ServerAddress("drive.example"), accessToken: "secret-access-1",
        expiresAt: clock.now.addingTimeInterval(expiresIn), refreshToken: "secret-refresh-1", username: "ada",
        deviceID: testDeviceID)
}

func tokenAnswer(_ generation: Int, type: String = "Bearer") -> StubTransport.Answer {
    .init(
        body: """
            {"access_token": "secret-access-\(generation)", "token_type": "\(type)", "expires_in": 900,
             "refresh_token": "secret-refresh-\(generation)"}
            """)
}

func oauthError(_ code: String, status: Int = 400) -> StubTransport.Answer {
    .init(status: status, body: #"{"error": "\#(code)", "error_description": "x"}"#)
}

func problemAnswer(_ status: Int, retryAfter: Int? = nil) -> StubTransport.Answer {
    .init(
        status: status, body: #"{"code":"x","detail":"x","status":\#(status),"title":"x","type":"x"}"#,
        contentType: "application/problem+json", retryAfter: retryAfter)
}

func meAnswer(deviceID: String? = testDeviceID) -> StubTransport.Answer {
    .init(
        body: """
            {"auth_method": "device", "device_id": \(deviceID.map { "\"\($0)\"" } ?? "null"),
             "totp_enabled": false, "user": {"id": "u", "kind": "person", "username": "ada",
             "display_name": "Ada", "is_admin": false, "created_at": "2026-01-02T03:04:05Z", "disabled_at": null}}
            """)
}
