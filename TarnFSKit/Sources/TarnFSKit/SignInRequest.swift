import Foundation

/// One sign-in in the browser: what to open, and what the answer must match.
public struct SignInRequest: Sendable, Redacted {
    static let clientID = "tarnfs-mac"

    public let server: ServerAddress
    /// Where the loopback listener is.
    public let redirectURI: String
    /// The page to open in the browser. It contains the `state`, so do not log it.
    public let approveURL: URL
    let pkce: PKCE

    public init(server: ServerAddress, loopbackPort: UInt16) {
        self.init(server: server, loopbackPort: loopbackPort, pkce: PKCE())
    }

    init(server: ServerAddress, loopbackPort: UInt16, pkce: PKCE) {
        self.server = server
        self.pkce = pkce
        redirectURI = "http://127.0.0.1:\(loopbackPort)/callback"
        let query = [
            ("client_id", Self.clientID),
            ("redirect_uri", redirectURI),
            ("code_challenge", pkce.challenge),
            ("code_challenge_method", "S256"),
            ("state", pkce.state),
        ].map { "\($0)=\(Self.encode($1))" }.joined(separator: "&")
        // Cannot fail: the address is a checked URL and every value is encoded.
        approveURL = URL(string: "\(server.url.absoluteString)/oauth/approve?\(query)")!
    }

    /// What a request to the loopback listener was.
    public func classify(_ target: String) -> Callback {
        Callback(target: target, expectedState: pkce.state, server: server)
    }

    /// Encodes everything but the unreserved characters of RFC 3986, so `+` and `&` survive.
    private static func encode(_ value: String) -> String {
        let unreserved = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
        )
        return value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }
}
