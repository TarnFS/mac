import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// Why a typed server address was refused.
public enum ServerAddressError: Error, Equatable, Sendable {
    /// Not an address of the form `host`, `host:port` or `scheme://host:port/path`.
    case invalid
    case unsupportedScheme
    case userInfoNotAllowed
    case queryOrFragmentNotAllowed
    /// `http` to a host that is not on the local network. Use `https`.
    case insecureHTTP
}

/// The address of a TarnFS server, checked and in one normal form: lowercase scheme and host, no trailing slash.
///
/// Parsing is strict on purpose: the host that is judged to be local must be the one the request goes to.
/// Host names are ASCII (write international names in their `xn--` form) and IPv6 zone identifiers are refused.
public struct ServerAddress: Hashable, Sendable, Codable {
    public let url: URL
    /// Whether the host is on this Mac or the local network, judged by its name or address alone.
    public let isLocal: Bool

    public init(_ typed: String) throws(ServerAddressError) {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
            .union(CharacterSet(charactersIn: "\\"))
        guard !text.isEmpty, text.rangeOfCharacter(from: forbidden) == nil else { throw .invalid }

        var scheme = "https"
        if let separator = text.range(of: "://"), Self.isScheme(text[..<separator.lowerBound]) {
            scheme = text[..<separator.lowerBound].lowercased()
            text = String(text[separator.upperBound...])
        }
        guard scheme == "http" || scheme == "https" else { throw .unsupportedScheme }
        guard !text.contains("?"), !text.contains("#") else { throw .queryOrFragmentNotAllowed }

        let pathStart = text.firstIndex(of: "/") ?? text.endIndex
        let authority = text[..<pathStart]
        guard !authority.contains("@") else { throw .userInfoNotAllowed }
        let (host, port) = try Self.split(authority)

        let isLocal: Bool
        if host.hasPrefix("[") {
            guard let address = Self.ipv6(host.dropFirst().dropLast()) else { throw .invalid }
            isLocal = Self.isLocal(ipv6: address)
        } else {
            guard !host.isEmpty, host.utf8.allSatisfy(Self.isHostByte), !host.hasPrefix(".") else { throw .invalid }
            isLocal = Self.isLocal(name: host)
        }
        guard scheme == "https" || isLocal else { throw .insecureHTTP }

        var path = String(text[pathStart...])
        while path.hasSuffix("/") {
            path.removeLast()
        }
        var allowed = CharacterSet.urlPathAllowed
        allowed.insert("%")
        // Keeps existing escapes and encodes only what may not stand in a path.
        guard let encodedPath = path.addingPercentEncoding(withAllowedCharacters: allowed),
            let url = URL(string: "\(scheme)://\(host)\(port.map { ":\($0)" } ?? "")\(encodedPath)")
        else { throw .invalid }
        self.url = url
        self.isLocal = isLocal
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        do {
            try self.init(try container.decode(String.self))
        } catch let error as ServerAddressError {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "server address: \(error)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(url.absoluteString)
    }

    /// Whether `text` is a URL with the scheme, host and port of this address. Its path does not count.
    func hasSameOrigin(as text: String) -> Bool {
        guard text.contains("://"), let other = try? ServerAddress(text) else { return false }
        return Self.origin(of: url) == Self.origin(of: other.url)
    }

    /// Scheme, host and port, with the default port filled in. Both are lowercase already.
    private static func origin(of url: URL) -> [String] {
        let scheme = url.scheme ?? ""
        return [scheme, url.host ?? "", String(url.port ?? (scheme == "http" ? 80 : 443))]
    }

    private static func isScheme(_ text: Substring) -> Bool {
        guard let first = text.first, first.isASCII, first.isLetter else { return false }
        return text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }
    }

    /// Splits `host`, `host:port` or `[v6]:port`. The host comes back in lowercase.
    private static func split(_ authority: Substring) throws(ServerAddressError) -> (String, UInt16?) {
        let hostEnd: Substring.Index
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { throw .invalid }
            hostEnd = authority.index(after: close)
        } else {
            hostEnd = authority.firstIndex(of: ":") ?? authority.endIndex
        }
        let host = authority[..<hostEnd].lowercased()
        let rest = authority[hostEnd...]
        if rest.isEmpty {
            return (host, nil)
        }
        let digits = rest.dropFirst()
        guard rest.first == ":", digits.utf8.allSatisfy(isDigit), let port = UInt16(digits), port > 0 else {
            throw .invalid
        }
        return (host, port)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    private static func isHostByte(_ byte: UInt8) -> Bool {
        isDigit(byte) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || "-._".utf8.contains(byte)
    }

    private static func isLocal(name: String) -> Bool {
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        // A trailing dot makes a name fully qualified, so `ai.` is a public host.
        guard let last = labels.last, !last.isEmpty else { return false }
        // A host ending in a number is read as IPv4 in many notations (`127.1`, `2130706433`, `0x7f000001`,
        // `0177.0.0.1`). Only the plain dotted quad is judged.
        if last.utf8.allSatisfy(isDigit) || last.hasPrefix("0x") {
            return dottedQuad(labels).map(isLocal(ipv4:)) ?? false
        }
        // Not `*.localhost`: App Transport Security does not treat it as local.
        return labels.count == 1 || last == "local"
    }

    private static func dottedQuad(_ labels: [Substring]) -> [UInt8]? {
        guard labels.count == 4 else { return nil }
        let bytes = labels.compactMap { label -> UInt8? in
            guard label == "0" || !label.hasPrefix("0"), label.utf8.allSatisfy(isDigit) else { return nil }
            return UInt8(label)
        }
        return bytes.count == 4 ? bytes : nil
    }

    private static func isLocal(ipv4 bytes: [UInt8]) -> Bool {
        switch (bytes[0], bytes[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): true
        case (172, 16...31), (100, 64...127): true
        default: false
        }
    }

    private static func ipv6(_ text: Substring) -> [UInt8]? {
        var address = in6_addr()
        // Darwin's `inet_pton` also takes a zone identifier (`fe80::1%25en0`), so only address characters pass.
        guard text.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }),
            inet_pton(AF_INET6, String(text), &address) == 1
        else { return nil }
        return withUnsafeBytes(of: &address) { Array($0) }
    }

    private static func isLocal(ipv6 bytes: [UInt8]) -> Bool {
        let loopback = bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
        let uniqueLocal = bytes[0] & 0xfe == 0xfc
        let linkLocal = bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80
        return loopback || uniqueLocal || linkLocal
    }
}
