import Foundation

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// The secrets of one sign-in attempt: a PKCE verifier (RFC 7636, `S256`) and a `state`.
public struct PKCE: Sendable, Equatable, Redacted {
    let verifier: String
    let state: String

    /// Fresh values from the system's cryptographic random number generator.
    public init() {
        verifier = Self.random(bytes: 32)
        state = Self.random(bytes: 16)
    }

    init(verifier: String, state: String) {
        self.verifier = verifier
        self.state = state
    }

    var challenge: String { Self.challenge(for: verifier) }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func random(bytes count: Int) -> String {
        // `SystemRandomNumberGenerator` is cryptographically secure on Apple platforms and Linux.
        var generator = SystemRandomNumberGenerator()
        return base64URL(Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
