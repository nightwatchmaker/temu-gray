import Foundation
import Security

enum Key: String, CaseIterable {
    case deepseek = "deepseek_api_key"
    case elevenLabs = "elevenlabs_api_key"

    var label: String {
        switch self {
        case .deepseek: return "DeepSeek API key"
        case .elevenLabs: return "ElevenLabs API key"
        }
    }
}

/// Keys live in the Keychain when the signature allows it.
///
/// Ad-hoc signed apps installed on a jailbroken device often lack the
/// `application-identifier` entitlement, and then every `SecItem` call fails with
/// `errSecMissingEntitlement` (-34018). Rather than leave the app unusable, fall back
/// to a single protected file and tell the user which is in use.
final class KeyStore {
    static let shared = KeyStore()

    enum Backend: String {
        case keychain
        case protectedFile
    }

    private let service = "com.nightwatchmaker.temugray"
    private(set) var backend: Backend = .keychain

    private var fileURL: URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory,
                                                      in: .userDomainMask,
                                                      appropriateFor: nil,
                                                      create: true) else { return nil }
        return base.appendingPathComponent("keys.plist")
    }

    func load(_ key: Key) -> String? {
        if backend == .keychain, let value = keychainLoad(key) {
            return value
        }
        return fileLoad()[key.rawValue]
    }

    func save(_ value: String, for key: Key) {
        if backend == .keychain {
            switch keychainSave(value, for: key) {
            case .success:
                return
            case .missingEntitlement:
                backend = .protectedFile
            case .other:
                backend = .protectedFile
            }
        }
        var all = fileLoad()
        all[key.rawValue] = value
        fileSave(all)
    }

    // MARK: - Keychain

    private enum KeychainResult { case success, missingEntitlement, other }

    private func baseQuery(_ key: Key) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]
    }

    private func keychainLoad(_ key: Key) -> String? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecMissingEntitlement {
            backend = .protectedFile
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func keychainSave(_ value: String, for key: Key) -> KeychainResult {
        let data = Data(value.utf8)
        var query = baseQuery(key)
        let attributes: [String: Any] = [kSecValueData as String: data]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return .success }
        if updateStatus == errSecMissingEntitlement { return .missingEntitlement }

        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(query as CFDictionary, nil)
        if addStatus == errSecSuccess { return .success }
        if addStatus == errSecMissingEntitlement { return .missingEntitlement }
        return .other
    }

    // MARK: - Protected file fallback

    private func fileLoad() -> [String: String] {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    private func fileSave(_ values: [String: String]) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(values) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}
