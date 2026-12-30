import SwiftUI

struct PageTranslationSettings: View {
    @Environment(\.dismiss) private var dismiss
    @State private var config = PageTranslationConfig.current
    @State private var apiKey = ""
    @State private var error: String?
    @State private var keyLoaded = false

    private let languages = ["zh-Hans", "zh-Hant", "ja", "ko", "en", "fr", "de", "es", "it", "pt", "ru", "vi", "th", "id", "ar"]

    var body: some View {
        Form {
            Section {
                Picker(NSLocalizedString("PAGE_TRANSLATION_PROVIDER"), selection: $config.provider) {
                    if #available(iOS 18.0, *) {
                        Text(NSLocalizedString("PAGE_TRANSLATION_DEVICE")).tag(PageTranslationConfig.Provider.device)
                    }
                    Text(NSLocalizedString("PAGE_TRANSLATION_API")).tag(PageTranslationConfig.Provider.api)
                    Text(NSLocalizedString("PAGE_TRANSLATION_SHORTCUT")).tag(PageTranslationConfig.Provider.shortcut)
                }
                Picker(NSLocalizedString("PAGE_TRANSLATION_SOURCE"), selection: $config.source) {
                    Text(NSLocalizedString("AUTOMATIC")).tag("")
                    languageOptions
                }
                Picker(NSLocalizedString("PAGE_TRANSLATION_TARGET"), selection: $config.target) {
                    languageOptions
                }
            } footer: {
                Text(NSLocalizedString("PAGE_TRANSLATION_HINT"))
            }
            switch config.provider {
                case .device:
                    Section { Text(NSLocalizedString("PAGE_TRANSLATION_DEVICE_HINT")) }
                case .api:
                    Section {
                        TextField(NSLocalizedString("PAGE_TRANSLATION_URL"), text: $config.endpoint)
                            .keyboardType(.URL)
                            .onChange(of: config.endpoint) { _ in apiKey = "" }
                        TextField(NSLocalizedString("PAGE_TRANSLATION_MODEL"), text: $config.model)
                        SecureField(NSLocalizedString("API_KEY"), text: $apiKey)
                    } header: {
                        Text("Chat Completions")
                    } footer: {
                        Text(NSLocalizedString("PAGE_TRANSLATION_API_HINT"))
                    }
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                case .shortcut:
                    Section {
                        TextField(NSLocalizedString("PAGE_TRANSLATION_SHORTCUT_NAME"), text: $config.shortcut)
                            .disableAutocorrection(true)
                    } header: {
                        Text(NSLocalizedString("PAGE_TRANSLATION_SHORTCUT_NAME"))
                    } footer: {
                        Text(NSLocalizedString("PAGE_TRANSLATION_SHORTCUT_HINT"))
                    }
            }
            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle(NSLocalizedString("PAGE_TRANSLATION"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(NSLocalizedString("SAVE")) {
                    do {
                        try config.save(apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .disabled(config.provider == .api && !keyLoaded)
            }
        }
        .task(id: config.provider) {
            error = nil
            guard config.provider == .api, !keyLoaded else { return }
            do {
                if config.hasAPIKey { apiKey = try TranslationCredential.read(endpoint: config.endpoint) }
                keyLoaded = true
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private var languageOptions: some View {
        ForEach(languages, id: \.self) { code in
            Text(Locale.current.localizedString(forIdentifier: code) ?? code).tag(code)
        }
    }
}
