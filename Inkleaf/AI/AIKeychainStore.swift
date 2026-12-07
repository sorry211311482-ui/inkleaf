import Foundation
import Security

struct KeychainAIKeyStore: AIKeychainStoring {
    private let service = "com.example.inkleaf.ai.apikey"

    func saveAPIKey(_ key: String, for provider: AIProviderPreset) throws {
        guard !key.isEmpty else {
            try deleteAPIKey(for: provider)
            return
        }
        let query = query(for: provider)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let addStatus = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        let status = addStatus == errSecDuplicateItem
            ? SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            : addStatus
        guard status == errSecSuccess else { throw StoreError(status: status) }
    }

    func loadAPIKey(for provider: AIProviderPreset) -> String? {
        var query = query(for: provider)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func deleteAPIKey(for provider: AIProviderPreset) throws {
        let status = SecItemDelete(query(for: provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw StoreError(status: status)
        }
    }

    private func query(for provider: AIProviderPreset) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue
        ]
    }

    private struct StoreError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "无法更新 Keychain 中的 API Key（\(status)）。" }
    }
}

final class InMemoryAIKeychainStore: AIKeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [AIProviderPreset: String] = [:]

    func saveAPIKey(_ key: String, for provider: AIProviderPreset) {
        lock.withLock { keys[provider] = key.isEmpty ? nil : key }
    }

    func loadAPIKey(for provider: AIProviderPreset) -> String? {
        lock.withLock { keys[provider] }
    }

    func deleteAPIKey(for provider: AIProviderPreset) {
        lock.withLock { keys[provider] = nil }
    }
}
