import Foundation
import OpenAPIRuntime

/// The code or refresh token is spent, expired or revoked.
struct InvalidGrant: Error {}

/// A fresh pair of tokens.
struct TokenGrant: Sendable, Redacted {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
    /// Whether the access token can be used here. The refresh token was rotated either way.
    let isBearer: Bool
}

/// The token endpoint. Throws `InvalidGrant`, ``TarnFSError`` or `CancellationError`.
struct TokenService: Sendable {
    private let api: DriveAPI
    private let now: @Sendable () -> Date

    init(server: ServerAddress, transport: any ClientTransport, now: @escaping @Sendable () -> Date) {
        // The middleware never asks for a token for the `token` operation.
        api = DriveAPI(serverURL: server.url, transport: transport) { throw TarnFSError.unauthenticated }
        self.now = now
    }

    func exchange(code: String, verifier: String, redirectURI: String) async throws -> TokenGrant {
        try await send(
            .init(
                clientId: SignInRequest.clientID, code: code, codeVerifier: verifier,
                grantType: "authorization_code", redirectUri: redirectURI))
    }

    func refresh(_ refreshToken: String) async throws -> TokenGrant {
        try await send(
            .init(clientId: SignInRequest.clientID, grantType: "refresh_token", refreshToken: refreshToken))
    }

    private func send(_ form: Components.Schemas.TokenRequest) async throws -> TokenGrant {
        // Taken before the request, so the expiry errs on the early side.
        let sent = now()
        do {
            switch try await api.client.token(body: .urlEncodedForm(form)) {
            case .ok(let answer):
                let tokens = try answer.body.json
                return TokenGrant(
                    accessToken: tokens.accessToken,
                    refreshToken: tokens.refreshToken,
                    expiresAt: sent.addingTimeInterval(TimeInterval(tokens.expiresIn)),
                    isBearer: tokens.tokenType.lowercased() == "bearer")
            case .badRequest(let answer):
                if try answer.body.json.error == "invalid_grant" {
                    throw InvalidGrant()
                }
                throw TarnFSError.unexpectedAnswer
            case .tooManyRequests(let answer):
                let retryAfter = try answer.headers.retryAfter ?? answer.body.applicationProblemJson.retryAfter
                throw TarnFSError.rateLimited(retryAfter: retryAfter.map { Int($0) })
            case .internalServerError:
                throw TarnFSError.serverUnreachable
            case .undocumented(let status, let payload):
                // A 401 here says nothing about the saved sign-in; only `invalid_grant` does.
                throw status == 401 ? .unexpectedAnswer : TarnFSError.status(status, headers: payload.headerFields)
            }
        } catch let error as InvalidGrant {
            throw error
        } catch {
            throw TarnFSError.from(error)
        }
    }
}
