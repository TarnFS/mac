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

    /// Refresh tokens work once, so only one copy may run.
    @Test func aSecondCopyCannotBeStarted() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "LSMultipleInstancesProhibited") as? Bool == true)
    }

    /// `http` must stay limited to the local network.
    @Test func transportSecurityAllowsOnlyLocalNetworking() throws {
        let settings = try #require(
            Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any])
        #expect(Array(settings.keys) == ["NSAllowsLocalNetworking"])
        #expect(settings["NSAllowsLocalNetworking"] as? Bool == true)
    }

    @Test func theLocalNetworkPromptSaysWhy() {
        let reason = Bundle.main.object(forInfoDictionaryKey: "NSLocalNetworkUsageDescription") as? String
        #expect(reason == "TarnFS connects to your drive on the local network.")
    }
}
