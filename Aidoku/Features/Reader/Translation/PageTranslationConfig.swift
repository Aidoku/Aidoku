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

    case login = "PAGE_TRANSLATION_LOGIN_ERROR"
    case callback = "PAGE_TRANSLATION_CALLBACK_ERROR"
    case token = "PAGE_TRANSLATION_TOKEN_ERROR"
    case identity = "PAGE_TRANSLATION_IDENTITY_ERROR"
    case permission = "PAGE_TRANSLATION_PERMISSION_ERROR"
    case models = "PAGE_TRANSLATION_MODELS_ERROR"
    case usage = "PAGE_TRANSLATION_LIMIT"
    case revoke = "PAGE_TRANSLATION_REVOKE"

    var errorDescription: String? { NSLocalizedString(rawValue) }
}

struct PageTranslationConfig: Codable, Equatable {
    enum Provider: String, Codable {
        case device, api, shortcut, chatGPT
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

    // Optional for compatibility with saved settings from before automatic translation.
    var automatic: Bool?
    var chatModel: String?
    var automaticallyTranslates: Bool {
        automatic == true && provider != .shortcut && (provider != .chatGPT || chatModel?.isEmpty == false)
    }
    static let changed = Notification.Name("PageTranslation.configurationChanged")

    private static let settingsKey = "PageTranslation.configuration"
    static var current: Self {
        guard let data = UserDefaults.standard.data(forKey: settingsKey),
              let settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return settings
    }

    func validate(requireModel: Bool = true) throws {
        guard source != target, !target.isEmpty else { throw PageTranslationError.language }
        switch provider {
            case .device:
                if #unavailable(iOS 18) { throw PageTranslationError.local }
            case .api:
                guard let url = URL(string: endpoint), url.scheme == "https", url.host?.isEmpty == false,
                      url.user == nil, url.password == nil, url.fragment == nil, url.query == nil,
                      !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { throw PageTranslationError.configuration }
            case .chatGPT:
                guard !requireModel || chatModel?.isEmpty == false else { throw PageTranslationError.login }
            case .shortcut:
                guard !shortcut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PageTranslationError.configuration
                }
        }
    }

    func preferences(planReady: Bool) throws -> Self {
        var saved = self
        if provider == .chatGPT && !planReady {
            saved.chatModel = nil
            saved.automatic = false
        }
        try saved.validate(requireModel: planReady)
        saved.automatic = saved.automaticallyTranslates
        return saved
    }

    func save(apiKey: String, planReady: Bool = false) throws {
        var saved = try preferences(planReady: planReady)
        if provider == .api {
            if hasAPIKey || !apiKey.isEmpty {
                try TranslationCredential.store(apiKey, endpoint: endpoint)
            }
            saved.hasAPIKey = !apiKey.isEmpty
        }
        UserDefaults.standard.set(try JSONEncoder().encode(saved), forKey: Self.settingsKey)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}

// Bind the credential to the exact URL so editing the endpoint cannot forward an existing key.
enum TranslationCredential {
    private struct Entry: Codable {
        let endpoint: String
        let key: String
    }

    static func read(endpoint: String) throws -> String {
        guard let data = try data(account: "api") else { return "" }
        let entry = try JSONDecoder().decode(Entry.self, from: data)
        return entry.endpoint == endpoint ? entry.key : ""
    }

    static func store(_ key: String, endpoint: String) throws {
        let data = key.isEmpty ? nil : try JSONEncoder().encode(Entry(endpoint: endpoint, key: key))
        try write(data, account: "api")
    }

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Aidoku.PageTranslation",
            kSecAttrAccount as String: account
        ]
    }

    static func data(account: String) throws -> Data? {
        var request = query(account: account)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw PageTranslationError.keychain }
        return data
    }

    static func write(_ data: Data?, account: String) throws {
        let query = query(account: account)
        guard let data else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw PageTranslationError.keychain }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw PageTranslationError.keychain }
    }
}
