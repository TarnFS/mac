import Foundation
import TarnFSKit

func testSignIn(expiresIn: TimeInterval = 900) throws -> SavedSignIn {
    SavedSignIn(
        server: try ServerAddress("drive.example"), accessToken: "secret-access-1",
        // Whole seconds, so two calls in one test give equal values.
        expiresAt: Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 3600).rounded() * 3600 + expiresIn),
        refreshToken: "secret-refresh-1", username: "ada", deviceID: "device-1")
}
