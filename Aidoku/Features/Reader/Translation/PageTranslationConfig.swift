import Foundation
import Security

enum PageTranslationError: String, LocalizedError {
    case image = "PAGE_TRANSLATION_IMAGE"
    case empty = "PAGE_TRANSLATION_EMPTY"
    case language = "PAGE_TRANSLATION_LANGUAGE_ERROR"
    case configuration = "PAGE_TRANSLATION_CONFIG_ERROR"
    case keychain = "PAGE_TRANSLATION_KEY_ERROR"
    case response = "PAGE_TRANSLATION_INVALID"
    case shortcut = "PAGE_TRANSLATION_SHORTCUT_ERROR"
    case local = "PAGE_TRANSLATION_LOCAL_ERROR"

    var errorDescription: String? { NSLocalizedString(rawValue) }
}

struct PageTranslationConfig: Codable, Equatable {
    enum Provider: String, Codable {
        case device, api, shortcut
    }

    var provider: Provider = {
        if #available(iOS 18.0, *) { return .device }
        return .api
    }()
    var source = ""
    var target = "zh-Hans"
    var endpoint = "https://api.openai.com/v1/chat/completions"
    var hasAPIKey = false
    var model = ""
    var shortcut = "Aidoku Translate"

    private static let settingsKey = "PageTranslation.configuration"
    static var current: Self {
        guard let data = UserDefaults.standard.data(forKey: settingsKey),
              let settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return settings
    }

    func validate() throws {
        guard source != target, !target.isEmpty else { throw PageTranslationError.language }
        switch provider {
            case .device:
                if #unavailable(iOS 18) { throw PageTranslationError.local }
            case .api:
                guard let url = URL(string: endpoint), url.scheme == "https", url.host?.isEmpty == false,
                      url.user == nil, url.password == nil, url.fragment == nil, url.query == nil,
                      !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { throw PageTranslationError.configuration }
            case .shortcut:
                guard !shortcut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PageTranslationError.configuration
                }
        }
    }

    func save(apiKey: String) throws {
        try validate()
        var saved = self
        if provider == .api {
            if hasAPIKey || !apiKey.isEmpty {
                try TranslationCredential.store(apiKey, endpoint: endpoint)
            }
            saved.hasAPIKey = !apiKey.isEmpty
        }
        UserDefaults.standard.set(try JSONEncoder().encode(saved), forKey: Self.settingsKey)
    }
}

// Bind the credential to the exact URL so editing the endpoint cannot forward an existing key.
enum TranslationCredential {
    private struct Entry: Codable {
        let endpoint: String
        let key: String
    }

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Aidoku.PageTranslation",
            kSecAttrAccount as String: "api"
        ]
    }

    static func read(endpoint: String) throws -> String {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data,
              let entry = try? JSONDecoder().decode(Entry.self, from: data) else { throw PageTranslationError.keychain }
        return entry.endpoint == endpoint ? entry.key : ""
    }

    static func store(_ key: String, endpoint: String) throws {
        if key.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw PageTranslationError.keychain }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(Entry(endpoint: endpoint, key: key)),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw PageTranslationError.keychain }
    }
}
