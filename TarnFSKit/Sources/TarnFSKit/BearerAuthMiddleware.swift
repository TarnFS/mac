import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Signs every request except the one that asks for tokens.
struct BearerAuthMiddleware: ClientMiddleware {
    let accessToken: DriveAPI.AccessTokenProvider
    /// Given a token the server refused, returns another one. `nil` when there is no way to get one.
    var replaceToken: (@Sendable (String) async throws -> String)?

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        // The token provider may itself call `token` to refresh, so it must not be asked here.
        guard operationID != Operations.Token.id else {
            return try await next(request, body, baseURL)
        }
        var request = request
        let token = try await accessToken()
        request.headerFields[.authorization] = "Bearer \(token)"
        let answer = try await next(request, body, baseURL)
        // A body that can be read only once is gone, so such a request is not repeated.
        let repeatable = body.map { $0.iterationBehavior == .multiple } ?? true
        guard answer.0.status == .unauthorized, repeatable, let replaceToken else { return answer }
        request.headerFields[.authorization] = "Bearer \(try await replaceToken(token))"
        return try await next(request, body, baseURL)
    }
}
