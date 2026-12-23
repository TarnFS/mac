import Foundation
import HTTPTypes
import OpenAPIRuntime
import OpenAPIURLSession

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
        transport: any ClientTransport = URLSessionTransport(),
        accessToken: @escaping AccessTokenProvider
    ) {
        client = Client(
            serverURL: serverURL.appending(path: "api/v1"),
            configuration: Configuration(dateTranscoder: ServerDateTranscoder()),
            transport: transport,
            middlewares: [BearerAuthMiddleware(accessToken: accessToken)]
        )
    }

    public func me() async throws -> Me {
        let me = try await client.me().ok.body.json
        return Me(userID: me.user.id, username: me.user.username, deviceID: me.deviceId)
    }
}

/// Signs every request except the one that asks for tokens.
private struct BearerAuthMiddleware: ClientMiddleware {
    let accessToken: DriveAPI.AccessTokenProvider

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var request = request
        // The token provider may itself call `token` to refresh, so it must not be asked here.
        if operationID != Operations.Token.id {
            request.headerFields[.authorization] = "Bearer \(try await accessToken())"
        }
        return try await next(request, body, baseURL)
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
