import Foundation
import TarnFSKit

/// Whole seconds and fixed for the run, so two calls give equal values.
private let testStart = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())

func testSignIn(expiresIn: TimeInterval = 900) throws -> SavedSignIn {
    SavedSignIn(
        server: try ServerAddress("drive.example"), accessToken: "secret-access-1",
        expiresAt: testStart.addingTimeInterval(expiresIn),
        refreshToken: "secret-refresh-1", username: "ada", deviceID: "device-1")
}
