import Foundation
import Testing

@testable import TarnFSKit

@Test func challengeMatchesTheRFC7636Vector() {
    #expect(
        PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
            == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
    )
}

@Test func freshValuesAreURLSafeAndUnique() {
    let a = PKCE()
    let b = PKCE()

    #expect(a.verifier.count == 43)
    #expect(a.state.count == 22)
    #expect((a.verifier + a.state).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) })
    #expect(a.verifier != b.verifier)
    #expect(a.state != b.state)
}

@Test func approveURLEncodesEveryValue() throws {
    let request = SignInRequest(
        server: try ServerAddress("drive.example/base"),
        loopbackPort: 5000,
        pkce: PKCE(verifier: "verifier", state: "a b+c&d=e#f")
    )

    #expect(request.redirectURI == "http://127.0.0.1:5000/callback")
    #expect(
        request.approveURL.absoluteString
            == "https://drive.example/base/oauth/approve?client_id=tarnfs-mac"
            + "&redirect_uri=http%3A%2F%2F127.0.0.1%3A5000%2Fcallback"
            + "&code_challenge=\(PKCE.challenge(for: "verifier"))&code_challenge_method=S256"
            + "&state=a%20b%2Bc%26d%3De%23f"
    )
}

@Test(
    arguments: [
        ("/callback?code=abc&state=S&iss=https%3A%2F%2Fdrive.example", Callback.code("abc")),
        ("/callback?state=S&code=a%2Bb&iss=https%3A%2F%2Fdrive.example", .code("a+b")),
        ("/callback?state=S&code=a+b&iss=https%3A%2F%2Fdrive.example", .code("a b")),
        ("/callback?state=S&code=100%&iss=https%3A%2F%2Fdrive.example", .code("100%")),
        ("/callback?state=S&code=abc&iss=https%3A%2F%2Fdrive.example#x", .code("abc")),
        ("/callback?state=S&code=first&code=second&iss=https%3A%2F%2Fdrive.example", .otherIssuer),
        ("/callback?code=abc&state=X", .invalid),
        ("/callback?code=abc&state=SS", .invalid),
        ("/callback?code=abc&state=X&state=S", .invalid),
        ("/callback?code=abc", .invalid),
        ("/callback?state=S", .invalid),
        ("/callback?state=S&code=", .invalid),
        ("/callback", .invalid),
        ("/callback?error=access_denied&state=S", .denied("access_denied")),
        ("/callback?error=access_denied&code=abc&state=S", .denied("access_denied")),
        ("/callback?error=access_denied", .invalid),
        ("/callback?error=access_denied&state=X", .invalid),
        ("/favicon.ico", .other),
        ("/callback/?state=S&code=abc", .other),
        ("/callbackx?state=S&code=abc", .other),
        ("callback?state=S&code=abc", .other),
        ("", .other),
    ]
)
func callbacksAreClassified(target: String, expected: Callback) throws {
    let request = SignInRequest(
        server: try ServerAddress("drive.example"), loopbackPort: 1, pkce: PKCE(verifier: "v", state: "S"))

    // `description` is redacted, so compare without printing.
    let matches = request.classify(target) == expected
    #expect(matches)
}

@Test(
    arguments: [
        // The server, what it names as issuer, and whether that is itself.
        ("drive.example", "https://drive.example", true),
        ("drive.example", "HTTPS://Drive.Example", true),
        ("drive.example", "https://drive.example/", true),
        ("drive.example", "https://drive.example:443", true),
        ("drive.example:443", "https://drive.example", true),
        ("http://nas.local", "http://nas.local:80", true),
        ("drive.example:8443/files", "https://drive.example:8443", true),
        ("drive.example/files", "https://drive.example", true),
        ("http://[::1]:8080", "http://[::1]:8080", true),
        ("drive.example", "https://evil.example", false),
        ("drive.example", "https://drive.example.evil.example", false),
        ("drive.example", "https://drive.example@evil.example", false),
        ("drive.example", "https://drive.example:8443", false),
        ("drive.example:8443", "https://drive.example", false),
        ("drive.example", "https://drive.example:80", false),
        ("drive.example", "http://drive.example", false),
        ("http://nas.local", "https://nas.local", false),
        ("drive.example", "drive.example", false),
        ("drive.example", "", false),
    ]
)
func aCodeNeedsTheServerAsIssuer(server: String, issuer: String, itself: Bool) throws {
    let request = SignInRequest(
        server: try ServerAddress(server), loopbackPort: 1, pkce: PKCE(verifier: "v", state: "S"))
    var target = URLComponents()
    target.path = "/callback"
    target.queryItems = [
        .init(name: "code", value: "c"), .init(name: "state", value: "S"), .init(name: "iss", value: issuer),
    ]

    let matches = request.classify(try #require(target.string)) == (itself ? .code("c") : .otherIssuer)
    #expect(matches)
}

@Test(
    arguments: [
        ("code=c&state=S", Callback.noIssuer),
        ("code=c&state=S&iss=https%3A%2F%2Fevil.example&iss=https%3A%2F%2Fdrive.example", .otherIssuer),
        ("code=c&state=S&iss=https%3A%2F%2Fdrive.example&iss=https%3A%2F%2Fevil.example", .otherIssuer),
        ("code=c&state=S&iss=https%3A%2F%2Fdrive.example&iss=https%3A%2F%2Fdrive.example", .otherIssuer),
        // Planted through the redirect URI, in front of what the server appends.
        ("iss=https%3A%2F%2Fdrive.example&code=c&state=S&iss=https%3A%2F%2Freal.example", .otherIssuer),
        // The same with a server too old to send one: the planted one is the only one.
        ("iss=https%3A%2F%2Fdrive.example&code=c&state=S", .otherIssuer),
        ("code=planted&code=c&state=S&iss=https%3A%2F%2Fdrive.example", .otherIssuer),
        ("code=&code=c&state=S&iss=https%3A%2F%2Fdrive.example", .otherIssuer),
        ("code=planted&iss=https%3A%2F%2Fdrive.example&code=c&state=S", .otherIssuer),
        ("state=S&code=c&state=S&iss=https%3A%2F%2Fdrive.example", .otherIssuer),
        ("code=c&state=S&iss=https%3A%2F%2Fdrive.example&state=X", .otherIssuer),
        // Names count after decoding.
        ("%69ss=https%3A%2F%2Fdrive.example&code=c&state=S", .otherIssuer),
        ("code=c&state=S&iss=https%3A%2F%2Fdrive.example&%69ss=https%3A%2F%2Fdrive.example", .otherIssuer),
        ("%63ode=planted&code=c&state=S&iss=https%3A%2F%2Fdrive.example", .otherIssuer),
        ("st%61te=S&code=c&state=S&iss=https%3A%2F%2Fdrive.example", .otherIssuer),
        ("%63ode=c&st%61te=S&%69ss=https%3A%2F%2Fdrive.example", .code("c")),
        ("state=S&code=c&iss=https%3A%2F%2Fdrive.example", .code("c")),
        ("code=c&iss=https%3A%2F%2Fdrive.example&state=S", .code("c")),
        // The state comes first.
        ("code=c&state=X&iss=https%3A%2F%2Fevil.example", .invalid),
        ("code=c&state=X", .invalid),
        // A refusal gives nothing away, so it needs no issuer.
        ("error=access_denied&state=S&iss=https%3A%2F%2Fevil.example", .denied("access_denied")),
    ]
)
func theIssuerIsCheckedAfterTheState(query: String, expected: Callback) throws {
    let request = SignInRequest(
        server: try ServerAddress("drive.example"), loopbackPort: 1, pkce: PKCE(verifier: "v", state: "S"))

    let matches = request.classify("/callback?\(query)") == expected
    #expect(matches)
}

@Test(
    arguments: [
        ("GET /callback?code=a HTTP/1.1\r\nHost: x\r\n\r\n", "/callback?code=a"),
        ("GET / HTTP/1.0\r\n", "/"),
        ("GET /x HTTP/1.1\n", "/x"),
        ("POST /callback HTTP/1.1\r\n", nil),
        ("get /callback HTTP/1.1\r\n", nil),
        ("GET /callback HTTP/2.0\r\n", nil),
        ("GET /callback HTTP/1.\r\n", nil),
        ("GET /callback HTTP/1.11\r\n", nil),
        ("GET /callback\r\n", nil),
        ("GET  /callback HTTP/1.1\r\n", nil),
        ("GET http://evil/callback HTTP/1.1\r\n", nil),
        ("\r\nGET /callback HTTP/1.1\r\n", nil),
        ("", nil),
    ]
)
func requestTargetsComeFromGetRequestLines(head: String, target: String?) {
    #expect(Callback.target(ofRequestHead: Data(head.utf8)) == target)
}

@Test func signInSecretsAreNotPrinted() throws {
    let pkce = PKCE(verifier: "secret-verifier", state: "secret-state")
    let request = SignInRequest(server: try ServerAddress("drive.example"), loopbackPort: 1, pkce: pkce)

    for value: Any in [pkce, request, Callback.code("secret-code"), [Callback.code("secret-code")]] {
        var dumped = ""
        dump(value, to: &dumped)
        #expect(!"\(value) \(String(reflecting: value)) \(dumped)".contains("secret"))
    }
}
