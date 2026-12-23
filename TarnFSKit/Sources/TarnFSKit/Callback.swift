/// A request to the loopback listener.
public enum Callback: Equatable, Sendable, Redacted {
    /// The redirect with a code, the right state and the server itself as issuer.
    case code(String)
    /// The redirect with `error=...` and the right state.
    case denied(String)
    /// The redirect with a code and the right state, but approved by another server (RFC 9207), or with
    /// parameters that are repeated or out of order.
    case otherIssuer
    /// The redirect with a code and the right state, from a server that does not say who it is.
    case noIssuer
    /// The callback path with a wrong or missing state, or without a code.
    case invalid
    /// Some other path, such as a favicon.
    case other

    /// - Parameter target: The request target, such as `/callback?code=..&state=..`.
    init(target: String, expectedState: String, server: ServerAddress) {
        let beforeFragment = target.prefix { $0 != "#" }
        let path = beforeFragment.prefix { $0 != "?" }
        guard path == "/callback" else {
            self = .other
            return
        }
        let parameters = Self.parameters(beforeFragment.dropFirst(path.count + 1))
        func first(_ name: String) -> String? {
            parameters.first { $0.name == name }?.value
        }
        // The state comes first: nothing else is believed without it.
        guard let state = first("state"), Self.constantTimeEquals(state, expectedState) else {
            self = .invalid
            return
        }
        if let error = first("error") {
            self = .denied(error)
        } else {
            self = Self.codeAnswer(parameters, server: server)
        }
    }

    /// What a query with the right state and no error says about its code.
    ///
    /// Whoever sends the browser to the approve page chooses the redirect URI, query included, and the server
    /// appends `code`, `state` and `iss` to it. So a parameter may have been planted in front of the server's
    /// own: each must be there once, and `iss` after `code`.
    private static func codeAnswer(_ parameters: [(name: String, value: String)], server: ServerAddress) -> Callback {
        func positions(_ name: String) -> [Int] {
            parameters.indices.filter { parameters[$0].name == name }
        }
        let codes = positions("code")
        let issuers = positions("iss")
        guard let code = codes.first, codes.count > 1 || !parameters[code].value.isEmpty else { return .invalid }
        guard codes.count == 1, positions("state").count == 1 else { return .otherIssuer }
        guard let issuer = issuers.first else { return .noIssuer }
        guard issuers.count == 1, issuer > code, server.hasSameOrigin(as: parameters[issuer].value) else {
            return .otherIssuer
        }
        return .code(parameters[code].value)
    }

    /// The request target of a raw HTTP request head, if its first line is a `GET` of HTTP/1.x.
    public static func target(ofRequestHead head: some Sequence<UInt8>) -> String? {
        var line: [UInt8] = []
        for byte in head {
            if byte == UInt8(ascii: "\n") { break }
            line.append(byte)
        }
        if line.last == UInt8(ascii: "\r") {
            line.removeLast()
        }
        let parts = line.split(separator: UInt8(ascii: " "), omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].elementsEqual("GET".utf8), parts[1].first == UInt8(ascii: "/"),
            parts[2].count == 8, parts[2].starts(with: "HTTP/1.".utf8),
            let minor = parts[2].last, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(minor)
        else { return nil }
        return String(decoding: parts[1], as: UTF8.self)
    }

    /// Takes the same time wherever the two first differ. Only the length can be told apart.
    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let a = Array(a.utf8)
        let b = Array(b.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// Decodes a query as `application/x-www-form-urlencoded`.
    private static func parameters(_ query: Substring) -> [(name: String, value: String)] {
        query.split(separator: "&").map { pair in
            let name = pair.prefix { $0 != "=" }
            return (decode(name), decode(pair.dropFirst(name.count + 1)))
        }
    }

    private static func decode(_ text: Substring) -> String {
        let bytes = Array(text.utf8)
        var decoded: [UInt8] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "%"), index + 2 < bytes.count,
                let high = Character(Unicode.Scalar(bytes[index + 1])).hexDigitValue,
                let low = Character(Unicode.Scalar(bytes[index + 2])).hexDigitValue
            {
                decoded.append(UInt8(high << 4 | low))
                index += 3
            } else {
                decoded.append(bytes[index] == UInt8(ascii: "+") ? UInt8(ascii: " ") : bytes[index])
                index += 1
            }
        }
        return String(decoding: decoded, as: UTF8.self)
    }
}
