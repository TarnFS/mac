import Foundation
import Security
import TarnFSKit

/// The saved sign-in as one generic password item, never synchronized to other devices.
///
/// This is the login keychain. The data protection keychain needs an application identifier from a
/// provisioning profile, and the app is only ad-hoc signed today. So a new build may make macOS ask before it
/// reads an item an older build wrote. Once there is a Developer ID: add the keychain access group
/// entitlement, set `kSecUseDataProtectionKeychain` in ``query``, add the item with `kSecAttrAccessible` set
/// to `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, and move an existing item over.
struct KeychainStore: CredentialStore {
    private let service: String
    /// `SecItem` calls block, so they run here: off the main actor and off the concurrency pool.
    private let queue = DispatchQueue(label: "com.tarnfs.mac.keychain")

    init(service: String = "com.tarnfs.mac") {
        self.service = service
    }

    func load() async throws -> SavedSignIn? {
        try await run { [service] in
            var query = Self.query(service)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var found: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &found)
            if status == errSecItemNotFound {
                return nil
            }
            guard status == errSecSuccess, let data = found as? Data,
                let signIn = try? JSONDecoder().decode(SavedSignIn.self, from: data)
            else { throw TarnFSError.storage }
            return signIn
        }
    }

    func save(_ signIn: SavedSignIn) async throws {
        try await run { [service] in
            guard let data = try? JSONEncoder().encode(signIn) else { throw TarnFSError.storage }
            let value = [kSecValueData as String: data]
            // Updated in place, so there is no moment without a saved sign-in.
            var status = SecItemUpdate(Self.query(service) as CFDictionary, value as CFDictionary)
            if status == errSecItemNotFound {
                let item = Self.query(service).merging(value) { $1 }
                status = SecItemAdd(item as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw TarnFSError.storage }
        }
    }

    func delete() async throws {
        try await run { [service] in
            let status = SecItemDelete(Self.query(service) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw TarnFSError.storage }
        }
    }

    private static func query(_ service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "sign-in",
            kSecAttrSynchronizable as String: false,
        ]
    }

    private func run<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}
