import Foundation
import Testing

@testable import TarnFSKit

@Test(
    arguments: [
        ("drive.example", "https://drive.example"),
        ("  drive.example\n", "https://drive.example"),
        ("HTTPS://Drive.Example/", "https://drive.example"),
        ("https://drive.example:8443", "https://drive.example:8443"),
        ("drive.example/files//", "https://drive.example/files"),
        ("https://drive.example/Files/a%20b", "https://drive.example/Files/a%20b"),
        ("https://drive.example/a@b", "https://drive.example/a@b"),
        ("localhost:8080", "https://localhost:8080"),
        ("http://localhost:8080/", "http://localhost:8080"),
        ("https://10.evil.com", "https://10.evil.com"),
        ("https://127.1", "https://127.1"),
        ("https://[2001:db8::1]:8443/x", "https://[2001:db8::1]:8443/x"),
    ]
)
func addressesAreNormalized(typed: String, expected: String) throws {
    #expect(try ServerAddress(typed).url.absoluteString == expected)
}

@Test(
    arguments: [
        "localhost", "127.0.0.1", "127.255.0.3", "10.0.0.1", "172.16.0.1", "172.31.255.255",
        "192.168.1.1", "169.254.0.1", "100.64.0.1", "100.127.255.255", "[::1]", "[fc00::1]", "[fd12:3456::1]",
        "[fe80::1]", "[febf::1]", "nas.local", "a.b.local", "nas", "my_nas",
    ]
)
func httpIsAcceptedForLocalHosts(host: String) throws {
    #expect(try ServerAddress("http://\(host):8080").url.absoluteString == "http://\(host):8080")
    #expect(try ServerAddress(host).isLocal)
}

@Test(
    arguments: [
        "drive.example", "10.evil.com", "127.0.0.1.evil.com", "192.168.1.1.nip.io", "localhost.evil.com",
        "evil.local.com", "evillocalhost.com", "nas.", "localhost.",
        "a.localhost", "8.8.8.8", "0.0.0.0", "9.255.255.255",
        "11.0.0.1", "172.15.0.1", "172.32.0.1", "192.169.0.1", "169.253.0.1", "100.63.0.1", "100.128.0.1",
        "2130706433", "0x7f000001", "0x7f.0.0.1", "127.0.0.0x1", "0177.0.0.1", "010.0.0.1", "127.1",
        "10.0.0.256", "1.10.0.0.1", "[::]", "[2001:db8::1]", "[fe00::1]", "[fec0::1]", "[::ffff:10.0.0.1]",
    ]
)
func httpIsRefusedForEverythingElse(host: String) {
    #expect(throws: ServerAddressError.insecureHTTP) { try ServerAddress("http://\(host)") }
}

@Test(arguments: ["drive.example", "8.8.8.8", "localhost.", "[2001:db8::1]"])
func otherHostsAreNotLocal(host: String) throws {
    #expect(try !ServerAddress(host).isLocal)
}

@Test(
    arguments: [
        ("", ServerAddressError.invalid),
        ("   ", .invalid),
        ("https://", .invalid),
        ("https:///path", .invalid),
        ("http:/drive.example", .invalid),
        ("ftp:drive.example", .invalid),
        ("ftp://drive.example", .unsupportedScheme),
        ("file:///etc", .unsupportedScheme),
        ("https://user@drive.example", .userInfoNotAllowed),
        ("https://user:pass@drive.example", .userInfoNotAllowed),
        ("http://127.0.0.1@evil.com", .userInfoNotAllowed),
        ("https://drive.example?a=1", .queryOrFragmentNotAllowed),
        ("https://drive.example/#x", .queryOrFragmentNotAllowed),
        ("https://drive.example:", .invalid),
        ("https://drive.example:0", .invalid),
        ("https://drive.example:65536", .invalid),
        ("https://drive.example:+80", .invalid),
        ("https://drive example", .invalid),
        ("http://evil.com\\@localhost", .invalid),
        ("http://localhost%2eevil.com", .invalid),
        ("http://１２７.0.0.1", .invalid),
        ("https://bücher.example", .invalid),
        ("https://.example", .invalid),
        ("https://[::1", .invalid),
        ("https://[::1]x", .invalid),
        ("https://[drive]", .invalid),
        ("https://[fe80::1%25en0]", .invalid),
    ]
)
func badAddressesAreRefused(typed: String, error: ServerAddressError) {
    #expect(throws: error) { try ServerAddress(typed) }
}

@Test func addressesRoundTripThroughCodable() throws {
    let address = try ServerAddress("drive.example/files")

    let data = try JSONEncoder().encode([address])

    #expect(try JSONDecoder().decode([ServerAddress].self, from: data) == [address])
}

@Test func decodingChecksTheAddressAgain() {
    #expect(throws: DecodingError.self) {
        try JSONDecoder().decode([ServerAddress].self, from: Data(#"["http://drive.example"]"#.utf8))
    }
}
