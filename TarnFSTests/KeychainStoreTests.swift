import Foundation
import Security
import TarnFSKit
import Testing

@testable import TarnFS

/// Uses the real login keychain, under a service name of its own.
@Suite struct KeychainStoreTests {
    private let service = "com.tarnfs.mac.tests.\(UUID().uuidString)"

    private var everyItem: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }

    private func items() -> Int {
        var query = everyItem
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var found: CFTypeRef?
        SecItemCopyMatching(query as CFDictionary, &found)
        return (found as? [Any])?.count ?? 0
    }

    @Test func savingUpdatingAndDeleting() async throws {
        defer { SecItemDelete(everyItem as CFDictionary) }
        let store = KeychainStore(service: service)
        #expect(try await store.load() == nil)

        var signIn = try testSignIn()
        try await store.save(signIn)
        #expect(try await store.load() == signIn)

        signIn.refreshToken = "secret-refresh-2"
        try await store.save(signIn)
        #expect(try await store.load() == signIn)
        #expect(items() == 1)

        try await store.delete()
        #expect(try await store.load() == nil)
        #expect(items() == 0)
        try await store.delete()
    }

    @Test func anItemThatMakesNoSenseIsAStorageErrorAndCanBeReplaced() async throws {
        defer { SecItemDelete(everyItem as CFDictionary) }
        var item = everyItem
        item[kSecAttrAccount as String] = "sign-in"
        item[kSecValueData as String] = Data("nonsense".utf8)
        #expect(SecItemAdd(item as CFDictionary, nil) == errSecSuccess)
        let store = KeychainStore(service: service)

        await #expect(throws: TarnFSError.storage) { try await store.load() }

        try await store.save(try testSignIn())
        #expect(try await store.load() == testSignIn())
    }
}
