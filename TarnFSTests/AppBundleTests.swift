import Foundation
import Testing

/// The tests run inside the app, so `Bundle.main` is the built TarnFS.app.
@Suite struct AppBundleTests {
    /// Signing, stored settings and updates all depend on this identifier.
    @Test func bundleIdentifierIsStable() {
        #expect(Bundle.main.bundleIdentifier == "com.tarnfs.mac")
    }

    @Test func versionIsSet() throws {
        let version = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        #expect(version.split(separator: ".").count == 3)
    }
}
