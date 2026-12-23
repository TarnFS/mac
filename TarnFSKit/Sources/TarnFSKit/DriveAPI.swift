import Foundation
import HTTPTypes
import OpenAPIRuntime

/// The API of one TarnFS drive.
public struct DriveAPI: Sendable {
    /// Returns an access token that is valid now. Called for every request that needs one.
    public typealias AccessTokenProvider = @Sendable () async throws -> String

    /// The signed-in caller.
    public struct Me: Sendable, Equatable {
        public let userID: String
        public let username: String
        /// `nil` unless the request used the access token of a device.
        public let deviceID: String?
    }

    let client: Client

    /// - Parameter serverURL: The address of the drive, without `/api/v1`. It may have a path.
    public init(
        serverURL: URL,
        transport: any ClientTransport = DriveTransport.shared,
        accessToken: @escaping AccessTokenProvider
    ) {
        self.init(
            serverURL: serverURL, transport: transport,
            middleware: BearerAuthMiddleware(accessToken: accessToken))
    }

    /// Without a middleware no request is signed.
    init(serverURL: URL, transport: any ClientTransport, middleware: BearerAuthMiddleware?) {
        client = Client(
            serverURL: serverURL.appending(path: "api/v1"),
            configuration: Configuration(dateTranscoder: ServerDateTranscoder()),
            transport: transport,
            middlewares: middleware.map { [$0] } ?? []
        )
    }

    /// Throws a ``TarnFSError``, or `CancellationError`.
    public func me() async throws -> Me {
        do {
            switch try await client.me() {
            case .ok(let answer):
                let me = try answer.body.json
                return Me(userID: me.user.id, username: me.user.username, deviceID: me.deviceId)
            case .unauthorized:
                throw TarnFSError.unauthenticated
            case .undocumented(let status, let payload):
                throw TarnFSError.status(status, headers: payload.headerFields)
            }
        } catch {
            throw TarnFSError.from(error)
        }
    }
}

/// ISO 8601, with or without fractional seconds.
private struct ServerDateTranscoder: DateTranscoder {
    func encode(_ date: Date) throws -> String {
        try ISO8601DateTranscoder.iso8601WithFractionalSeconds.encode(date)
    }

    func decode(_ string: String) throws -> Date {
        do {
            return try ISO8601DateTranscoder.iso8601WithFractionalSeconds.decode(string)
        } catch {
            return try ISO8601DateTranscoder.iso8601.decode(string)
        }
    }
}
