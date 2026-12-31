//
//  SettingView.swift
//  Aidoku
//
//  Created by Skitty on 3/25/24.
//

import AidokuRunner
import AuthenticationServices
import CommonCrypto
import LocalAuthentication
import SafariServices
import SwiftUI
import WebKit

/// View for a given AidokuRunner Setting.
struct SettingView: View {
    let source: AidokuRunner.Source?
    let setting: Setting
    var namespace: String?
    var onChange: ((String) -> Void)?

    @Binding var hidden: Bool

    @Environment(\.settingPageContent) private var pageContentHandler
    @Environment(\.settingCustomContent) private var customContentHandler

    @Binding private var stringListBinding: [String]
    @Binding private var stringBinding: String
    @Binding private var doubleBinding: Double

    @State private var requires: Bool
    @State private var requiresFalse: Bool
    @State private var toggleValue: Bool
    @State private var textValue: String

    @State private var valueChangeTask: Task<Void, Never>?
    @State private var showLoginAlert = false
    @State private var showLogoutAlert = false
    @State private var showLoginFailAlert = false
    @State private var showLoginWebConfirm = false
    @State private var showLoginWebView = false
    @State private var showButtonConfirm = false
    @State private var showSafari = false
    @State private var loginCookies: [String: String] = [:]
    @State private var loginLocalStorage: [String: String] = [:]
    @State private var username = ""
    @State private var password = ""
    @State private var skippedFirst = false
    @State private var loginLoading = false
    @State private var loginReload = false
    @State private var session: ASWebAuthenticationSession?
    @State private var pageIsActive = false

    @StateObject private var userDefaultsObserver: UserDefaultsObserver // causes view to refresh when setting changes (e.g. when resetting)
    @StateObject private var requiresObserver: UserDefaultsObserver

    @FocusState private var fieldFocused: Bool
#if os(macOS)
    @Environment(\.macNavigationCoordinator) private var macNavigationCoordinator
#endif

    // empty view controller to support login view presentation
    private static var loginShimController = LoginShimViewController()

    init(
        source: AidokuRunner.Source? = nil,
        setting: Setting,
        namespace: String? = nil,
        hidden: Binding<Bool> = .constant(false),
        onChange: ((String) -> Void)? = nil
    ) {
        self.source = source

        // localize the setting title
        // used because the language setting comes from the AidokuRunner package, where it can't be localized
        var setting = setting
        setting.title = NSLocalizedString(setting.title)

        self.setting = setting
        self.namespace = namespace
        self.onChange = onChange
        self._hidden = hidden

        // need to use this before all properties are initialized
        func key(_ key: String) -> String {
            if key.isEmpty {
                key
            } else if let namespace {
                "\(namespace).\(key)"
            } else {
                key
            }
        }

        _userDefaultsObserver = StateObject(wrappedValue: UserDefaultsObserver(key: key(setting.key)))

        var keys: [String] = []
        if let requires = setting.requires {
            let (observedKeys, result) = Self.parseRequires(value: requires, namespace: namespace)
            _requires = State(initialValue: result)
            keys.append(contentsOf: observedKeys)
        } else {
            _requires = State(initialValue: true)
        }
        if let requiresFalse = setting.requiresFalse {
            let (observedKeys, result) = Self.parseRequires(value: requiresFalse, namespace: namespace)
            _requiresFalse = State(initialValue: result)
            keys.append(contentsOf: observedKeys)
        } else {
            _requiresFalse = State(initialValue: false)
        }
        _requiresObserver = StateObject(wrappedValue: UserDefaultsObserver(keys: keys))

        switch setting.value {
            case .select, .picker:
                _stringListBinding = Binding.constant([])
                _stringBinding = SettingsStore.shared.binding(key: key(setting.key))
                _doubleBinding = Binding.constant(0)
            case .multiselect:
                _stringListBinding = SettingsStore.shared.binding(key: key(setting.key))
                _stringBinding = Binding.constant("")
                _doubleBinding = Binding.constant(0)
            case .editableList:
                _stringListBinding = SettingsStore.shared.binding(key: key(setting.key))
                _stringBinding = Binding.constant("")
                _doubleBinding = Binding.constant(0)
            case .stepper:
                _stringListBinding = Binding.constant([])
                _stringBinding = Binding.constant("")
                _doubleBinding = SettingsStore.shared.binding(key: key(setting.key))
            default:
                _stringListBinding = Binding.constant([])
                _stringBinding = Binding.constant("")
                _doubleBinding = Binding.constant(0)
        }
        if case .toggle = setting.value {
            let value: Bool = if setting.key == "true" {
                true
            } else {
                SettingsStore.shared.get(key: key(setting.key))
            }
            _toggleValue = State(initialValue: value)
        } else {
            _toggleValue = State(initialValue: false)
        }
        if case .text = setting.value {
            _textValue = State(initialValue: SettingsStore.shared.get(key: key(setting.key)))
        } else {
            _textValue = State(initialValue: "")
        }
    }

    static func parseRequires(value: String, namespace: String? = nil) -> (observedKeys: [String], result: Bool) {
        // need to use this before all properties are initialized
        func key(_ key: String) -> String {
            let key = key.trim()
            return if key.isEmpty || key == "true" {
                key
            } else if let namespace {
                "\(namespace).\(key)"
            } else {
                key
            }
        }
        func isTrue(_ key: String, target: String? = nil) -> Bool {
            if key == "true" {
                return true
            }
            let storedValue = UserDefaults.standard.string(forKey: key)
            if let target {
                return storedValue == target
            } else {
                return storedValue != nil && storedValue != "0"
            }
        }

        let statements = value
            .components(separatedBy: "&&")
            .map { $0.trim() }
            .filter { !$0.isEmpty }

        var observedKeys: [String] = []
        var result = true

        for statement in statements {
            let components = statement.components(separatedBy: "==")

            let statementResult: Bool

            if components.count == 2 {
                let observedKey = key(components[0])
                let targetValue = components[1].trim()
                observedKeys.append(observedKey)
                statementResult = isTrue(observedKey, target: targetValue)
            } else {
                let observedKey = key(statement)
                observedKeys.append(observedKey)
                statementResult = isTrue(observedKey)
            }

            result = result && statementResult
        }

        return (observedKeys, result)
    }

    var body: some View {
        content
#if os(macOS)
            // setting rows are Buttons (often wrapping a NavigationLink); AppKit's default
            // bordered bezel would turn each row into a grey card
            .buttonStyle(.plain)
#endif
            .id(setting.type.requiresKey ? key(setting.key) : String(setting.hashValue))
            .onReceive(userDefaultsObserver.$observedValues) { _ in
                // skip the initial value load
                if !skippedFirst {
                    skippedFirst = true
                    return
                }
                handleValueChange()
            }
            .onReceive(requiresObserver.$observedValues) { _ in
                if let requires = setting.requires {
                    self.requires = Self.parseRequires(value: requires, namespace: namespace).result
                }
                if let requiresFalse = setting.requiresFalse {
                    self.requiresFalse = Self.parseRequires(value: requiresFalse, namespace: namespace).result
                }
            }
    }

    /// iOS: NavigationLink(isActive:). macOS: the value-based NavigationStack ignores
    /// isActive links, so the row label pushes through the stack's coordinator instead.
    @ViewBuilder
    func settingLink<Destination: View, Label: View>(
        destination: Destination,
        @ViewBuilder label: () -> Label
    ) -> some View {
#if os(macOS)
        label()
            .contentShape(Rectangle())
            .onChange(of: pageIsActive) { _, active in
                guard active else { return }
                pageIsActive = false
                macNavigationCoordinator?.push(destination)
            }
#else
        NavigationLink(destination: destination, isActive: $pageIsActive, label: label)
#endif
    }

    @ContentBuilder
    private var content: some View {
        switch setting.value {
            case let .group(value):
                groupView(value: value)
            case let .select(value):
                selectView(value: value)
            case let .multiselect(value):
                multiSelectView(value: value)
            case let .toggle(value):
                toggleView(value: value)
            case let .stepper(value):
                stepperView(value: value)
            case let .segment(value):
                segmentView(value: value)
            case let .text(value):
                textView(value: value)
            case let .button(value):
                buttonView(value: value)
            case let .link(value):
                linkView(value: value)
            case let .login(value):
                loginView(value: value)
            case let .page(value):
                pageView(value: value)
            case let .editableList(value):
                editableListView(value: value)
            case let .picker(value):
                pickerView(value: value)
            case .custom:
                customView()
        }
    }

    /// Returns a settings key with the valid namespace
    private func key(_ key: String) -> String {
        if let namespace {
            "\(namespace).\(key)"
        } else {
            key
        }
    }

    private func handleValueChange() {
        onChange?(key(setting.key))

        valueChangeTask?.cancel()
        valueChangeTask = Task {
            // debounce change notification(s) with 500ms delay
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }

            func refresh() {
                for refresh in setting.refreshes {
                    NotificationCenter.default.post(name: Notification.Name("refresh-\(refresh)"), object: nil)
                }
            }
            if let source, let notification = setting.notification {
                do {
                    try await source.handleNotification(notification: notification)
                } catch {
                    LogManager.logger.error("Error handling setting notification for \(source.key): \(error)")
                }
            }
            refresh()

            switch setting.value {
                case .toggle: toggleValue = SettingsStore.shared.get(key: key(setting.key)) as Bool
                case .text: textValue = SettingsStore.shared.get(key: key(setting.key)) as String
                default: break
            }

            let value: Any? = switch setting.value {
                case .select: stringBinding
                case .multiselect: stringListBinding
                case .toggle: toggleValue
                case .stepper: doubleBinding
                case .segment: SettingsStore.shared.get(key: key(setting.key)) as Int
                case .text: textValue
                case .editableList: stringListBinding
                case .picker: stringBinding
                default: nil
            }
            let notificationName = setting.notification ?? key(setting.key)
            NotificationCenter.default.post(name: .init(notificationName), object: value)
        }
    }

    private func auth() async -> Bool {
        let context = LAContext()
        let success: Bool

        do {
            success = try await context.evaluatePolicy(
                .defaultPolicy,
                localizedReason: NSLocalizedString("AUTH_TO_OPEN")
            )
        } catch {
            // The error is to be displayed to users, so we can ignore it.
            return false
        }

        return success
    }

    private var disabled: Bool {
        !requires || requiresFalse
    }

    private let disabledOpacity: CGFloat = 0.5
}

// MARK: Group View
extension SettingView {
    @ContentBuilder
    func groupView(value: GroupSetting) -> some View {
        if !disabled {
            let body = ForEach(value.items.indices, id: \.self) { offset in
                let setting = value.items[offset]
                SettingView(source: source, setting: setting, namespace: namespace, onChange: onChange)
                    .tag(setting.key.isEmpty ? UUID().uuidString : key(setting.key))
            }
            if let footer = value.footer.flatMap({ NSLocalizedString($0) }) {
                if !setting.title.isEmpty {
                    Section {
                        body
                    } header: {
                        Text(setting.title)
                    } footer: {
                        Text(footer)
                    }
                } else {
                    Section {
                        body
                    } footer: {
                        Text(footer)
                    }
                }
            } else if !setting.title.isEmpty {
                Section(setting.title) {
                    body
                }
            } else {
                Section {
                    body
                }
            }
        }
    }
}

// MARK: Select View
extension SettingView {
    @ContentBuilder
    func selectView(value: SelectSetting) -> some View {
        Button {
            if value.authToOpen ?? false {
                Task {
                    let success = await auth()
                    if success {
                        pageIsActive = true
                    }
                }
            } else {
                pageIsActive = true
            }
        } label: {
            settingLink(
                destination: SelectDestination(
                    setting: setting,
                    value: value,
                    key: key(setting.key),
                    stringBinding: $stringBinding
                )
                .environment(\.settingPageContent, pageContentHandler)
            ) {
                HStack {
                    Text(setting.title)
                        .lineLimit(1)
                    Spacer()

                    let title = value.values
                        .firstIndex { $0 == stringBinding }
                        .flatMap { value.titles?[safe: $0] }
                    Text(title ?? stringBinding)
                        .foregroundStyle(Color.secondaryLabel)
                        .lineLimit(1)
                }
            }
            .environment(\.isEnabled, true) // remove double disabled effect
        }
        .foregroundStyle(.primary)
        .disabled(disabled)
        .opacity({
            if #available(iOS 26.0, *) {
                1 // ios 26 has the correct disabled style
            } else {
                disabled ? disabledOpacity : 1
            }
        }())
    }

    private struct SelectDestination: View {
        let setting: Setting
        let value: SelectSetting
        let key: String

        @Binding var stringBinding: String

        @Environment(\.settingPageContent) private var pageContentHandler

        var body: some View {
            Group {
                if let content = pageContentHandler?(setting.key) {
                    content
                } else {
                    List {
                        ForEach(value.values.indices, id: \.self) { offset in
                            let item = value.values[offset]
                            let selected = stringBinding == item
                            Button {
                                stringBinding = item
                            } label: {
                                HStack {
                                    Text(value.titles?[safe: offset] ?? item)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                    .onChange(of: stringBinding) { newValue in
                        SettingsStore.shared.set(key: key, value: newValue)
                    }
                }
            }
            .navigationTitle(setting.title)
        }
    }
}

extension SettingView {
    @ContentBuilder
    func multiSelectView(value: MultiSelectSetting) -> some View {
        Button {
            if value.authToOpen ?? false {
                Task {
                    let success = await auth()
                    if success {
                        pageIsActive = true
                    }
                }
            } else {
                pageIsActive = true
            }
        } label: {
            settingLink(
                destination: MultiSelectDestination(
                    setting: setting,
                    value: value,
                    key: key(setting.key),
                    stringListBinding: $stringListBinding
                )
                .environment(\.settingPageContent, pageContentHandler)
            ) {
                Text(setting.title)
            }
            .environment(\.isEnabled, true) // remove double disabled effect
            .lineLimit(1)
        }
        .foregroundStyle(.primary)
        .disabled(disabled)
        .opacity({
            if #available(iOS 26.0, *) {
                1
            } else {
                disabled ? disabledOpacity : 1
            }
        }())
    }

    private struct MultiSelectDestination: View {
        let setting: Setting
        let value: MultiSelectSetting
        let key: String

        @Binding var stringListBinding: [String]

        @Environment(\.settingPageContent) private var pageContentHandler

        var body: some View {
            Group {
                if let content = pageContentHandler?(setting.key) {
                    content
                } else {
                    List {
                        ForEach(value.values.indices, id: \.self) { offset in
                            let item = value.values[offset]
                            let selected = stringListBinding.contains(item)
                            Button {
                                if !selected {
                                    stringListBinding.append(item)
                                } else {
                                    stringListBinding.removeAll { $0 == item }
                                }
                            } label: {
                                HStack {
                                    Text(value.titles?[safe: offset] ?? item)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                    .onChange(of: stringListBinding) { _ in
                        SettingsStore.shared.set(key: key, value: stringListBinding)
                    }
                }
            }
            .navigationTitle(setting.title)
        }
    }
}

// MARK: Toggle View
extension SettingView {
    @ContentBuilder
    func toggleView(value: ToggleSetting) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(setting.title)
                    .lineLimit(1)
                if let subtitle = value.subtitle {
                    Text(NSLocalizedString(subtitle))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .opacity(disabled ? disabledOpacity : 1)
            .padding(.vertical, {
                if #available(iOS 26.0, *) {
                    0
                } else if value.subtitle != nil {
                    2
                } else {
                    0
                }
            }())

            Spacer()

            Toggle(isOn: $toggleValue) {
                EmptyView()
            }
            .labelsHidden()
            .onChange(of: toggleValue) { newValue in
                guard !disabled else { return }
                if (value.authToDisable ?? false) && !newValue {
                    Task {
                        let success = await auth()
                        if success {
                            SettingsStore.shared.set(key: key(setting.key), value: false)
                        } else {
                            toggleValue = true
                        }
                    }
                } else {
                    SettingsStore.shared.set(key: key(setting.key), value: newValue)
                }
            }
        }
        .disabled(disabled)
    }
}

// MARK: Stepper View
extension SettingView {
    @ContentBuilder
    func stepperView(value: StepperSetting) -> some View {
        HStack {
            Text(setting.title)
                .lineLimit(1)
            Spacer()
            if value.maximumValue >= value.minimumValue {
                Text(String(format: "%g", doubleBinding))
                    .foregroundStyle(Color.secondaryLabel)
                    .lineLimit(1)
                Stepper(
                    "",
                    value: $doubleBinding,
                    in: value.minimumValue...value.maximumValue,
                    step: value.stepValue ?? 1
                )
                .labelsHidden()
            } else {
                Text("Error: Invalid stepper range")
            }
        }
        .opacity(disabled ? disabledOpacity : 1)
        .disabled(disabled)
        .transition(.opacity)
    }
}

// MARK: Segment View
extension SettingView {
    @ContentBuilder
    func segmentView(value: SegmentSetting) -> some View {
        HStack {
            Text(setting.title)
                .opacity(disabled ? disabledOpacity : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
            Spacer()
            Picker("", selection: SettingsStore.shared.binding(key: key(setting.key)) as Binding<Int>) {
                ForEach(value.options.indices, id: \.self) { offset in
                    Text(value.options[offset])
                        .tag(offset)
                }
            }
            .pickerStyle(.segmented)
        }
        .disabled(disabled)
    }
}

// MARK: Text View
extension SettingView {
    @ContentBuilder
    func textView(value: TextSetting) -> some View {
        let autocapitalizationType: TextInputAutocapitalization? = value.autocapitalizationType.flatMap {
            switch UITextAutocapitalizationType(rawValue: $0) ?? .sentences {
                case .none: .never
                case .words: .words
                case .sentences: .sentences
                case .allCharacters: .characters
                @unknown default: .sentences
            }
        }
        let returnKeyType: SubmitLabel = value.returnKeyType.flatMap {
            switch UIReturnKeyType(rawValue: $0) ?? .default {
                case .default: .return
                case .go: .go
                case .join: .join
                case .next: .next
                case .route: .route
                case .search: .search
                case .send: .send
                case .done: .done
                case .continue: .continue

                case .google: .return
                case .yahoo: .return
                case .emergencyCall: .return
                @unknown default: .return
            }
        } ?? .return

        HStack {
            if !setting.title.isEmpty {
                Text(setting.title)
                    .opacity(disabled ? disabledOpacity : 1)
                    .lineLimit(1)
                Spacer()
            }

            HStack(spacing: 4) {
                Group {
                    if value.secure ?? false {
                        SecureField(value.placeholder ?? "", text: $textValue)
                    } else {
                        TextField(value.placeholder ?? "", text: $textValue)
                    }
                }
                .focused($fieldFocused)
                .foregroundStyle(Color.secondaryLabel)
                .multilineTextAlignment(setting.title.isEmpty ? .leading : .trailing)
                .textInputAutocapitalization(autocapitalizationType)
                .autocorrectionDisabled(value.autocorrectionDisabled ?? false)
                .keyboardType(value.keyboardType.flatMap { UIKeyboardType(rawValue: $0) } ?? .default)
                .submitLabel(returnKeyType)
                .disabled(disabled)
                .onChange(of: fieldFocused) { isFocused in
                    // update setting value on unfocus (keyboard dismiss or submit)
                    if !isFocused {
                        SettingsStore.shared.set(key: key(setting.key), value: textValue)
                    }
                }

                if !textValue.isEmpty && fieldFocused {
                    ClearFieldButton {
                        textValue = ""
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }
}

// MARK: Button View
extension SettingView {
    @ContentBuilder
    func buttonView(value: ButtonSetting) -> some View {
        Button(setting.title, role: (value.destructive ?? false) ? .destructive : nil) {
            if value.confirmTitle != nil || value.confirmText != nil {
                showButtonConfirm = true
            } else {
                handleValueChange()
            }
        }
        .lineLimit(1)
        .disabled(disabled)
        .confirmationDialogOrAlert(
            value.confirmTitle ?? "",
            isPresented: $showButtonConfirm,
            titleVisibility: value.confirmTitle != nil ? .visible : .hidden
        ) {
            Button(NSLocalizedString("OK"), role: value.destructive ?? false ? .destructive : nil) {
                handleValueChange()
            }
            Button(NSLocalizedString("CANCEL"), role: .cancel) {}
        } message: {
            if let text = value.confirmText {
                Text(text)
            }
        }
    }
}

// MARK: Link View
extension SettingView {
    @ContentBuilder
    func linkView(value: LinkSetting) -> some View {
#if os(macOS)
        // macOS opens links in the default browser
        Button(setting.title) {
            if let url = URL(string: value.url) {
                NSWorkspace.shared.open(url)
            }
        }
        .lineLimit(1)
        .disabled(disabled)
#else
        Button(setting.title) {
            showSafari = true
        }
        .lineLimit(1)
        .fullScreenCover(isPresented: $showSafari) {
            SafariView(url: Binding.constant(URL(string: value.url)))
                .ignoresSafeArea()
        }
        .disabled(disabled)
#endif
    }
}

// MARK: Login View
extension SettingView {
    static let usernameKeySuffix = ".username"
    static let passwordKeySuffix = ".password"
    static let cookieKeysKeySuffix = ".keys"
    static let cookieValuesKeySuffix = ".values"
    static let localStoragePrefix = ".ls."

    @ContentBuilder
    func loginView(value: LoginSetting) -> some View {
        let key = key(setting.key)
        let loggedIn = !(SettingsStore.shared.get(key: key) as String).isEmpty
        Button {
            guard !loggedIn else {
                showLogoutAlert = true
                return
            }
            switch value.method {
                case .basic:
                    if #available(iOS 16.0, *) {
                        showLoginAlert = true
                    } else {
                        showLoginAlertView(value: value)
                    }
                case .oauth:
                    handleOAuthLogin(value: value)
                case .web:
                    showLoginWebConfirm = true
            }
        } label: {
            if loginLoading {
                ProgressView()
                    .progressViewStyle(.circular)
                    .frame(width: 20, height: 20)
            } else {
                Text(loggedIn ? value.logoutTitle ?? NSLocalizedString("LOGOUT") : setting.title)
                    .lineLimit(1)
            }
        }
        .disabled(disabled)
        .alert(setting.title, isPresented: $showLoginAlert) {
            // todo: if useEmail is true, we could verify that the email entered is valid before enabling the log in button
            let useEmail = value.useEmail ?? false
            TextField(useEmail ? NSLocalizedString("EMAIL") : NSLocalizedString("USERNAME"), text: $username)
                .textInputAutocapitalization(.never)
                .textContentType(useEmail ? .emailAddress : .username)
                .keyboardType(useEmail ? .emailAddress : .default)
                .autocorrectionDisabled()
                .submitLabel(.next)
            SecureField(NSLocalizedString("PASSWORD"), text: $password)
                .textContentType(.password)
                .submitLabel(.done)

            Button(NSLocalizedString("CANCEL"), role: .cancel) {
                username = SettingsStore.shared.get(key: key + Self.usernameKeySuffix)
                password = SettingsStore.shared.get(key: key + Self.passwordKeySuffix)
            }
            let is16 = UIDevice.current.systemVersion.hasPrefix("16.")
            Button(NSLocalizedString("LOGIN")) {
                handleBasicLogin(username: username, password: password)
            }
            // the disabled modifier just hides the button on iOS 15/16, so don't use it if we're on those versions
            .disabled(!is16 && (username.isEmpty || password.isEmpty))
        } message: {
            Text(NSLocalizedString("LOGIN_BASIC_TEXT"))
        }
        .alert(NSLocalizedString("LOGIN_WEBVIEW_WARNING"), isPresented: $showLoginWebConfirm) {
            Button(NSLocalizedString("CANCEL"), role: .cancel) {}
            Button(NSLocalizedString("LOGIN")) {
                showLoginWebView = true
            }
        } message: {
            Text(NSLocalizedString("LOGIN_WEBVIEW_WARNING_TEXT"))
        }
        .alert(NSLocalizedString("LOGOUT"), isPresented: $showLogoutAlert) {
            Button(NSLocalizedString("CANCEL"), role: .cancel) {}
            Button(NSLocalizedString("OK")) {
                SettingsStore.shared.remove(key: key + Self.usernameKeySuffix)
                SettingsStore.shared.remove(key: key + Self.passwordKeySuffix)
                SettingsStore.shared.remove(key: key + Self.cookieKeysKeySuffix)
                SettingsStore.shared.remove(key: key + Self.cookieValuesKeySuffix)
                // remove local storage
                if let localStorageKeys = value.localStorageKeys {
                    for lsKey in localStorageKeys {
                        SettingsStore.shared.remove(key: key + Self.localStoragePrefix + lsKey)
                    }
                }
                SettingsStore.shared.remove(key: key)
                username = ""
                password = ""
                if value.clearCookiesOnLogOut ?? false, let key = source?.key {
                    Task {
                        await WKWebsiteDataStore.forSource(key: key).clearRecords()
                    }
                }
            }
        } message: {
            Text(NSLocalizedString("LOGOUT_CONFIRM"))
        }
        .alert(NSLocalizedString("LOGIN_FAILED"), isPresented: $showLoginFailAlert) {
            Button(NSLocalizedString("OK"), role: .cancel) {}
        } message: {
            // todo: we can show message from source if they return an error message
            Text(NSLocalizedString("LOGIN_FAILED_TEXT"))
        }
        .sheet(isPresented: $showLoginWebView) {
            loginWebSheetView(value: value)
                .interactiveDismissDisabled()
        }
        .onAppear {
            username = SettingsStore.shared.get(key: key + Self.usernameKeySuffix)
            password = SettingsStore.shared.get(key: key + Self.passwordKeySuffix)
        }
    }

    // use uikit alert for ios 15, since it doesn't support text fields in alerts
    private func showLoginAlertView(value: LoginSetting) {
        guard let delegate = UIApplication.shared.appDelegate else {
            return
        }
        var usernameTextField: UITextField?
        var passwordTextField: UITextField?
        delegate.presentAlert(
            title: setting.title,
            message: NSLocalizedString("LOGIN_BASIC_TEXT"),
            actions: [
                UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel),
                UIAlertAction(title: NSLocalizedString("LOGIN"), style: .default) { _ in
                    guard
                        let username = usernameTextField?.text,
                        let password = passwordTextField?.text
                    else { return }
                    handleBasicLogin(username: username, password: password)
                }
            ],
            textFieldHandlers: [
                { textField in
                    let useEmail = value.useEmail ?? false
                    textField.placeholder = useEmail ? NSLocalizedString("EMAIL") : NSLocalizedString("USERNAME")
                    textField.textContentType = useEmail ? .emailAddress : .username
                    textField.keyboardType = useEmail ? .emailAddress : .default
                    textField.autocorrectionType = .no
                    textField.autocapitalizationType = .none
                    textField.returnKeyType = .next
                    usernameTextField = textField
                },
                { textField in
                    textField.isSecureTextEntry = true
                    textField.placeholder = NSLocalizedString("PASSWORD")
                    textField.textContentType = .password
                    textField.returnKeyType = .done
                    passwordTextField = textField
                }
            ]
        )
    }

    private func handleBasicLogin(username: String, password: String) {
        guard !(username.isEmpty || password.isEmpty) else {
            return
        }
        let key = key(setting.key)
        @MainActor
        func commit() {
            SettingsStore.shared.set(key: key + Self.usernameKeySuffix, value: username)
            SettingsStore.shared.set(key: key + Self.passwordKeySuffix, value: password)
            SettingsStore.shared.set(key: key, value: "logged_in") // set key to indicate logged in
        }
        if let source, source.features.handlesBasicLogin {
            loginLoading = true
            Task {
                do {
                    let success = try await source.handleBasicLogin(key: setting.key, username: username, password: password)
                    if success {
                        commit()
                    } else {
                        showLoginFailAlert = true
                    }
                } catch {
                    LogManager.logger.error("Error handling basic login for \(source.key): \(error)")
                    showLoginFailAlert = true
                }
                loginLoading = false

                self.username = SettingsStore.shared.get(key: key + Self.usernameKeySuffix)
                self.password = SettingsStore.shared.get(key: key + Self.passwordKeySuffix)
            }
        } else {
            commit()
        }
    }

    private func loginWebSheetView(value: LoginSetting) -> some View {
        PlatformNavigationStack {
            Group {
                if let url = value.url.flatMap({ URL(string: $0) }) {
                    WebView(
                        url,
                        key: source?.key,
                        localStorageKeys: value.localStorageKeys ?? [],
                        cookies: $loginCookies,
                        localStorage: $loginLocalStorage,
                        reloadToggle: $loginReload
                    )
                    .edgesIgnoringSafeArea(.bottom)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton {
                        showLoginWebView = false
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        loginReload = true
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .navigationTitle(setting.title)
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: loginCookies) { newValue in
                let key = key(setting.key)
                let keys = Array(newValue.keys)
                let values = keys.map { newValue[$0]! }
                SettingsStore.shared.set(key: key + Self.cookieKeysKeySuffix, value: keys)
                SettingsStore.shared.set(key: key + Self.cookieValuesKeySuffix, value: values)

                func commit() {
                    if newValue.isEmpty {
                        SettingsStore.shared.remove(key: key)
                    } else {
                        SettingsStore.shared.set(key: key, value: "logged_in") // set key to indicate logged in
                    }
                }

                if let source, source.features.handlesWebLogin {
                    Task {
                        do {
                            let success = try await source.handleWebLogin(key: setting.key, cookies: newValue)
                            if success {
                                showLoginWebView = false
                                commit()
                            }
                        } catch {
                            LogManager.logger.error("Error handling web login for \(source.key): \(error)")
                        }
                    }
                } else {
                    commit()
                }
            }
            .onChange(of: loginLocalStorage) { newValue in
                let key = key(setting.key)
                for (lsKey, lsValue) in newValue {
                    SettingsStore.shared.set(key: key + Self.localStoragePrefix + lsKey, value: lsValue)
                }
            }
        }
    }

    private func generateCodeVerifier() -> String {
        let length = 128
        let characters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"
        var codeVerifier = ""
        for _ in 0..<length {
            codeVerifier.append(characters.randomElement()!)
        }
        return codeVerifier
    }

    private func generateCodeChallenge(from codeVerifier: String) -> String {
        guard let data = codeVerifier.data(using: .ascii) else { return "" }
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes {
            _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &hash)
        }
        let hashData = Data(hash)
        return hashData.base64EncodedString(options: .endLineWithLineFeed)
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func handleOAuthLogin(value: LoginSetting) {
        let url: URL?

        if let urlString = value.url {
            url = URL(string: urlString)
        } else if let urlKey = value.urlKey {
            url = URL(string: SettingsStore.shared.get(key: key(urlKey)))
        } else {
            url = nil
        }

        guard var url else {
            LogManager.logger.error("Invalid login URL: \(value.url ?? "missing")")
            return
        }

        let key = key(setting.key)

        var codeVerifier: String?
        var clientId: String?
        var redirectUri: String?

        if value.pkce ?? false {
            guard var urlComponents = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                LogManager.logger.error("Malformed URL: \(url)")
                return
            }
            codeVerifier = generateCodeVerifier()
            SettingsStore.shared.set(key: key + ".codeVerifier", value: codeVerifier!)
            let codeChallenge = generateCodeChallenge(from: codeVerifier!)
            var queryItems = urlComponents.queryItems ?? []
            clientId = queryItems.first(where: { $0.name == "client_id" })?.value
            redirectUri = queryItems.first(where: { $0.name == "redirect_uri" })?.value
            queryItems.append(URLQueryItem(name: "code_challenge", value: codeChallenge))
            queryItems.append(URLQueryItem(name: "code_challenge_method", value: "S256"))
            queryItems.append(URLQueryItem(name: "response_type", value: "code"))
            urlComponents.queryItems = queryItems

            guard let pkceUrl = urlComponents.url else {
                LogManager.logger.error("Unable to create PKCE URL: \(urlComponents)")
                return
            }
            url = pkceUrl
        }

        session = ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: value.callbackScheme ?? "aidoku"
        ) { callback, error in
            guard let callback else {
                LogManager.logger.error("No callback URL received")
                return
            }

            loginLoading = true

            defer {
                loginLoading = false
            }

            if value.pkce ?? false, let tokenUrlString = value.tokenUrl {
                guard
                    let codeVerifier,
                    let urlComponents = URLComponents(url: callback, resolvingAgainstBaseURL: false),
                    let code = urlComponents.queryItems?.first(where: { $0.name == "code" })?.value
                else {
                    LogManager.logger.error("Missing code verifier or code")
                    return
                }

                guard let tokenUrl = URL(string: tokenUrlString) else {
                    LogManager.logger.error("Invalid token URL: \(tokenUrlString)")
                    return
                }

                var request = URLRequest(url: tokenUrl)
                request.httpMethod = "POST"
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

                var parameters: [String: String] = [
                    "grant_type": "authorization_code",
                    "code": code,
                    "code_verifier": codeVerifier
                ]
                if let redirectUri {
                    parameters["redirect_uri"] = redirectUri
                }
                if let clientId {
                    parameters["client_id"] = clientId
                }

                let bodyString = parameters.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
                request.httpBody = bodyString.data(using: .utf8)

                let task = URLSession.shared.dataTask(with: request) { data, _, error in
                    if let error {
                        LogManager.logger.error("Error requesting access token: \(error.localizedDescription)")
                        return
                    }

                    guard let data else {
                        LogManager.logger.error("No data received from access token request")
                        return
                    }

                    let result = String(decoding: data, as: Unicode.UTF8.self)

                    Task { @MainActor in
                        SettingsStore.shared.set(key: key, value: result)
                    }
                }

                task.resume()
            } else {
                if let error {
                    LogManager.logger.error("Error during login: \(error.localizedDescription)")
                }
                SettingsStore.shared.set(key: key, value: callback.absoluteString)

                if let notification = setting.notification {
                    if let source {
                        Task {
                            do {
                                try await source.handleNotification(notification: notification)
                            } catch {
                                LogManager.logger.error("Error handling setting notification for \(source.key): \(error)")
                            }
                        }
                    }
                    NotificationCenter.default.post(name: Notification.Name(notification), object: nil)
                }
            }
        }

        guard let session else { return }

        session.presentationContextProvider = Self.loginShimController
        session.start()
    }
}

// MARK: Page View
extension SettingView {
    @ContentBuilder
    func pageView(value: PageSetting) -> some View {
        Button {
            if value.authToOpen ?? false {
                Task {
                    let success = await auth()
                    if success {
                        pageIsActive = true
                    }
                }
            } else {
                pageIsActive = true
            }
        } label: {
            settingLink(
                destination: SettingPageDestination(
                    source: source,
                    setting: setting,
                    namespace: namespace,
                    onChange: onChange,
                    value: value
                )
                .environment(\.settingPageContent, pageContentHandler)
                .environment(\.settingCustomContent, customContentHandler)
            ) {
                if let icon = value.icon {
                    HStack(spacing: 15) {
                        SettingHeaderView.iconView(source: source, icon: SettingHeaderView.Icon.from(icon), size: 29)

                        Text(setting.title)
                            .lineLimit(1)

                        Spacer()
                    }
                } else {
                    Text(setting.title)
                        .lineLimit(1)
                }
            }
            .environment(\.isEnabled, true) // remove double disabled effect
        }
        .foregroundStyle(.primary)
        .disabled(disabled)
        .opacity({
            if #available(iOS 26.0, *) {
                1
            } else {
                disabled ? disabledOpacity : 1
            }
        }())
    }
}

private struct ScrollOffsetPreferenceKey: PreferenceKey {
    typealias Value = CGFloat
    static var defaultValue: CGFloat { .zero }
    static func reduce(value: inout Value, nextValue: () -> Value) {
        value += nextValue()
    }
}

struct SettingPageDestination: View {
    var source: AidokuRunner.Source?
    let setting: Setting
    var namespace: String?
    var onChange: ((String) -> Void)?

    let value: PageSetting
    var scrollTo: Setting?

    @Environment(\.settingPageContent) private var pageContentHandler
    @Environment(\.settingCustomContent) private var customContentHandler

    @State private var hidePageNavbarTitle = false

    @Namespace private var scrollSpace

    init(
        source: AidokuRunner.Source? = nil,
        setting: Setting,
        namespace: String? = nil,
        onChange: ((String) -> Void)? = nil,
        value: PageSetting,
        scrollTo: Setting? = nil
    ) {
        self.source = source
        self.setting = setting
        self.namespace = namespace
        self.onChange = onChange
        self.value = value
        self.scrollTo = scrollTo

        // init with hidden navbar title when header view will exist
        self._hidePageNavbarTitle = State(initialValue: value.icon != nil && value.info != nil)
    }

    var body: some View {
        Group {
            if let content = pageContentHandler?(setting.key) {
                content
            } else {
                ScrollViewReader { proxy in
                    List {
                        if let icon = value.icon, let subtitle = value.info {
                            SettingHeaderView(
                                source: source,
                                icon: SettingHeaderView.Icon.from(icon),
                                title: setting.title,
                                subtitle: subtitle
                            )
                            .background(GeometryReader { geo in
                                let offset = -geo.frame(in: .named(scrollSpace)).minY
                                Color.clear
                                    .preference(key: ScrollOffsetPreferenceKey.self, value: offset)
                            })
                        }
                        ForEach(value.items.indices, id: \.self) { offset in
                            let setting = value.items[offset]
                            SettingView(source: source, setting: setting, namespace: namespace, onChange: onChange)
                                .environment(\.settingPageContent, pageContentHandler)
                                .environment(\.settingCustomContent, customContentHandler)
                                .tag(setting.key.isEmpty ? UUID().uuidString : setting.key)
                        }
                    }
                    .coordinateSpace(name: scrollSpace)
                    .onPreferenceChange(ScrollOffsetPreferenceKey.self) { value in
                        hidePageNavbarTitle = value < 0
                    }
                    .onAppear {
                        if let scrollTo {
                            proxy.scrollTo(scrollTo.key, anchor: .center)
                        }
                    }
                    .scrollDismissesKeyboardInteractively()
                }
            }
        }
        .navigationTitle(hidePageNavbarTitle ? "" : setting.title)
        .navigationBarTitleDisplayMode({
            let hasHeaderView = value.icon != nil && value.info != nil
            if hasHeaderView || (value.inlineTitle ?? false) {
                return .inline
            } else {
                return .automatic
            }
        }())
    }
}

// MARK: Editable List View
extension SettingView {
    @ContentBuilder
    func editableListView(value: EditableListSetting) -> some View {
        let items = ForEach(stringListBinding, id: \.self) { item in
            Text(item)
                .lineLimit(value.lineLimit ?? 0)
        }
        .onDelete { indexSet in
            let newValues: [String] = stringListBinding.enumerated().compactMap { offset, item in
                if indexSet.contains(offset) {
                    nil
                } else {
                    item
                }
            }
            stringListBinding = newValues
        }
        .onMove { source, destination in
            var values = stringListBinding
            values.move(fromOffsets: source, toOffset: destination)
            stringListBinding = values
        }
        Group {
            if value.inline ?? false {
                items
                Button {
                    showListAddPrompt(value: value)
                } label: {
                    HStack {
                        Image(systemName: "plus")
                        Text(NSLocalizedString("ADD"))
                    }
                }
                .disabled(disabled)
            } else {
                NavigationLink {
                    List {
                        items
                    }
                    .navigationTitle(setting.title)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            EditButton()
                        }

                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                showListAddPrompt(value: value)
                            } label: {
                                Image(systemName: "plus")
                            }
                        }
                    }
                } label: {
                    Text(setting.title)
                }
                .disabled(disabled)
            }
        }
    }

    func showListAddPrompt(value: EditableListSetting) {
        var alertTextField: UITextField?
        UIApplication.shared.appDelegate?.presentAlert(
            title: setting.title,
            actions: [
                UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel),
                UIAlertAction(title: NSLocalizedString("ADD"), style: .default) { _ in
                    guard let text = alertTextField?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
                    stringListBinding.append(text)
                }
            ],
            textFieldHandlers: [
                { textField in
                    textField.placeholder = value.placeholder ?? ""
                    textField.autocorrectionType = .no
                    textField.returnKeyType = .done
                    alertTextField = textField
                }
            ],
            textFieldDisablesLastActionWhenEmpty: true
        )
    }
}

// MARK: Picker View
extension SettingView {
    @ContentBuilder
    func pickerView(value: PickerSetting) -> some View {
        Picker(selection: $stringBinding) {
            ForEach(value.values.indices, id: \.self) { offset in
                let item = value.values[offset]
                Text(value.titles?[safe: offset] ?? item).tag(item)
            }
        } label: {
            Text(setting.title)
                .lineLimit(1)
        }
        .onChange(of: stringBinding) { newValue in
            SettingsStore.shared.set(key: key(setting.key), value: newValue)
        }
        .disabled(disabled)
        .opacity({
            if #available(iOS 26.0, *) {
                1 // ios 26 has the correct disabled style
            } else {
                disabled ? disabledOpacity : 1
            }
        }())
    }
}

// MARK: Custom View
extension SettingView {
    @ContentBuilder
    func customView() -> some View {
        Group {
            if let customContentHandler {
                customContentHandler(setting)
            } else {
                Text("Missing custom content handler for key \(setting.key)")
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(disabled)
    }
}

#Preview {
    let settings: [Setting] = [
        .init(
            title: "Group",
            value: .group(.init(
                footer: "This is a footer.",
                items: [
                    .init(
                        key: "select",
                        title: "Select",
                        value: .select(.init(
                            values: ["1", "2", "3"],
                            titles: ["One", "Two", "Three"]
                        ))
                    ),
                    .init(
                        key: "multi-select",
                        title: "Multi-Select",
                        value: .multiselect(.init(
                            values: ["4", "5", "6"],
                            titles: ["Four", "Five", "Six"]
                        ))
                    ),
                    .init(
                        key: "switch",
                        title: "Switch",
                        value: .toggle(.init(
                            subtitle: "Switch Subtitle"
                        ))
                    )
                ]
            ))
        )
    ]
    return PlatformNavigationStack {
        List {
            ForEach(Array(settings.enumerated()), id: \.offset) { _, setting in
                SettingView(source: nil, setting: setting)
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}
