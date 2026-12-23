import Foundation

/// Everything that is kept of a sign-in.
public struct SavedSignIn: Sendable, Equatable, Codable, Redacted {
    public var server: ServerAddress
    public var accessToken: String
    /// When the access token stops working.
    public var expiresAt: Date
    /// Good for one refresh only. Presenting it twice revokes the device.
    public var refreshToken: String
    public var username: String
    public var deviceID: String

    public init(
        server: ServerAddress, accessToken: String, expiresAt: Date, refreshToken: String, username: String,
        deviceID: String
    ) {
        self.server = server
        self.accessToken = accessToken
        self.expiresAt = expiresAt
        self.refreshToken = refreshToken
        self.username = username
        self.deviceID = deviceID
    }
}
