import Foundation
import OpenAPIRuntime

/// The last step of signing in.
public enum SignIn {
    /// Exchanges the code of the callback for tokens, asks who signed in, saves that and returns the session.
    ///
    /// Throws a ``TarnFSError``, or `CancellationError`.
    public static func complete(
        _ request: SignInRequest,
        code: String,
        store: any CredentialStore,
        transport: any ClientTransport = DriveTransport.shared,
        now: @escaping @Sendable () -> Date = { Date() },
        revokeLimit: Duration = Session.defaultRevokeLimit
    ) async throws -> Session {
        let tokens = TokenService(server: request.server, transport: transport, now: now)
        let grant: TokenGrant
        do {
            grant = try await tokens.exchange(
                code: code, verifier: request.pkce.verifier, redirectURI: request.redirectURI)
        } catch is InvalidGrant {
            throw TarnFSError.signInDenied(reason: "invalid_grant")
        }
        guard grant.isBearer else { throw TarnFSError.unexpectedAnswer }

        let api = DriveAPI(serverURL: request.server.url, transport: transport) { grant.accessToken }
        let me: DriveAPI.Me
        do {
            me = try await api.me()
        } catch is TarnFSError {
            // Asked once more: the code is spent, so giving up here means signing in all over again.
            try Task.checkCancellation()
            me = try await api.me()
        }
        guard let deviceID = me.deviceID else { throw TarnFSError.unexpectedAnswer }

        let signIn = SavedSignIn(
            server: request.server, accessToken: grant.accessToken, expiresAt: grant.expiresAt,
            refreshToken: grant.refreshToken, username: me.username, deviceID: deviceID)
        // From here on the device is known, so a sign-in that does not finish does not leave it behind.
        do {
            try Task.checkCancellation()
            do {
                try await store.save(signIn)
            } catch {
                throw TarnFSError.storage
            }
        } catch {
            _ = await revokeDevice(deviceID, using: api, within: revokeLimit)
            throw error
        }
        return Session(signIn: signIn, store: store, transport: transport, now: now, revokeLimit: revokeLimit)
    }
}
