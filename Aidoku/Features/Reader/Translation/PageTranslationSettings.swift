import SwiftUI

struct PageTranslationSettings: View {
    @Environment(\.dismiss) private var dismiss
    @State private var config = PageTranslationConfig.current
    @State private var apiKey = ""
    @State private var error: String?
    @State private var keyLoaded = false
    @ObservedObject private var plan = ChatGPTPlan.shared
    @AppStorage("PageTranslation.welcomed") private var welcomed = false
    @State private var welcome = false

    private let languages = ["zh-Hans", "zh-Hant", "ja", "ko", "en", "fr", "de", "es", "it", "pt", "ru", "vi", "th", "id", "ar"]

    private var planReady: Bool {
        plan.connected && plan.permitted && plan.models.contains { $0.slug == config.chatModel }
    }

    var body: some View {
        Form {
            Section {
                Picker(NSLocalizedString("PAGE_TRANSLATION_PROVIDER"), selection: $config.provider) {
                    if #available(iOS 18.0, *) {
                        Text(NSLocalizedString("PAGE_TRANSLATION_DEVICE")).tag(PageTranslationConfig.Provider.device)
                    }
                    Text(NSLocalizedString("PAGE_TRANSLATION_CHATGPT")).tag(PageTranslationConfig.Provider.chatGPT)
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
            if config.provider != .shortcut {
                Section {
                    Toggle(NSLocalizedString("PAGE_TRANSLATION_AUTO"), isOn: Binding(
                        get: { config.automaticallyTranslates && (config.provider != .chatGPT || planReady) },
                        set: { config.automatic = $0 }
                    ))
                    .disabled(config.provider == .chatGPT && !planReady)
                } footer: {
                    Text(NSLocalizedString(config.provider == .device ? "PAGE_TRANSLATION_AUTO_LOCAL" : "PAGE_TRANSLATION_AUTO_REMOTE"))
                }
            }
            switch config.provider {
                case .chatGPT:
                    planSection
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
                        try config.save(apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines), planReady: planReady)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .disabled((config.provider == .api && !keyLoaded) ||
                    (config.provider == .chatGPT && plan.busy))
            }
        }
        .alert(NSLocalizedString("PAGE_TRANSLATION_CHATGPT"), isPresented: $welcome) {
            Button(NSLocalizedString("OK")) { welcomed = true }
        } message: {
            Text(NSLocalizedString("PAGE_TRANSLATION_PLAN_HINT"))
        }
        .onChange(of: config.provider) { _ in
            config.automatic = false
        }
        .task(id: config.provider) {
            error = nil
            if config.provider == .chatGPT {
                await plan.restore()
                selectModel()
            }
            guard config.provider == .api, !keyLoaded else { return }
            do {
                if config.hasAPIKey { apiKey = try TranslationCredential.read(endpoint: config.endpoint) }
                keyLoaded = true
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func selectModel() {
        if !plan.models.contains(where: { $0.slug == config.chatModel }) {
            config.chatModel = plan.models.first?.slug
        }
    }

    private var planSection: some View {
        Section {
            if plan.busy {
                ProgressView()
            } else {
                if plan.connected {
                    Label(NSLocalizedString("PAGE_TRANSLATION_SIGNED_IN"), systemImage: "person.crop.circle.badge.checkmark")
                }
                if plan.connected && !plan.models.isEmpty {
                    Picker(NSLocalizedString("PAGE_TRANSLATION_MODEL"), selection: $config.chatModel) {
                        ForEach(plan.models, id: \.slug) { model in
                            Text(model.display_name).tag(Optional(model.slug))
                        }
                    }
                } else {
                    Text(NSLocalizedString("PAGE_TRANSLATION_PENDING")).foregroundStyle(.secondary)
                    if plan.connected && plan.permitted {
                        Button(NSLocalizedString("RETRY")) {
                            Task {
                                await plan.restore()
                                selectModel()
                            }
                        }
                    }
                    Button(NSLocalizedString(plan.canReauthorize ? "PAGE_TRANSLATION_CONSENT" : "PAGE_TRANSLATION_SIGN_IN")) {
                        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                            .first(where: { $0.activationState == .foregroundActive })?.keyWindow else {
                            error = PageTranslationError.login.localizedDescription
                            return
                        }
                        Task {
                            await plan.signIn(anchor: window)
                            selectModel()
                            if planReady && !welcomed { welcome = true }
                        }
                    }
                }
                if plan.connected {
                    Button(NSLocalizedString("LOGOUT"), role: .destructive) {
                        Task {
                            await plan.signOut()
                            config.chatModel = nil
                            config.automatic = false
                        }
                    }
                }
            }
            Link(NSLocalizedString("PAGE_TRANSLATION_MANAGE"), destination: ChatGPTPlan.usage)
            if let message = plan.error { Text(message).foregroundStyle(.red) }
        } header: {
            Text(NSLocalizedString("PAGE_TRANSLATION_CHATGPT"))
        } footer: {
            Text(NSLocalizedString("PAGE_TRANSLATION_PLAN_HINT"))
        }
    }

    private var languageOptions: some View {
        ForEach(languages, id: \.self) { code in
            Text(Locale.current.localizedString(forIdentifier: code) ?? code).tag(code)
        }
    }
}
