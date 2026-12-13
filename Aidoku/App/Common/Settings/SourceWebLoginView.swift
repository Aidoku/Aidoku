//
//  SourceWebLoginView.swift
//  Aidoku
//
//  Created by atakan72 on 12/13/26.
//

import AidokuRunner
import SwiftUI

/// The web view of a login setting with the web method, storing the cookies and local storage under the setting's `key`.
struct SourceWebLoginView: View {
    let source: AidokuRunner.Source?
    let setting: Setting
    let login: LoginSetting
    /// The setting's key with its namespace.
    let key: String
    /// Called when the view is closed, or the source accepts the login.
    let onDismiss: () -> Void

    @State private var cookies: [String: String] = [:]
    @State private var localStorage: [String: String] = [:]
    @State private var reload = false

    var body: some View {
        PlatformNavigationStack {
            Group {
                if let url = login.url.flatMap({ URL(string: $0) }) {
                    WebView(
                        url,
                        key: source?.key,
                        localStorageKeys: login.localStorageKeys ?? [],
                        cookies: $cookies,
                        localStorage: $localStorage,
                        reloadToggle: $reload
                    )
                    .edgesIgnoringSafeArea(.bottom)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton {
                        onDismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        reload = true
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .navigationTitle(setting.title)
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: cookies) { newValue in
                let keys = Array(newValue.keys)
                let values = keys.map { newValue[$0]! }
                SettingsStore.shared.set(key: key + SettingView.cookieKeysKeySuffix, value: keys)
                SettingsStore.shared.set(key: key + SettingView.cookieValuesKeySuffix, value: values)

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
                                onDismiss()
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
            .onChange(of: localStorage) { newValue in
                for (lsKey, lsValue) in newValue {
                    SettingsStore.shared.set(key: key + SettingView.localStoragePrefix + lsKey, value: lsValue)
                }
            }
        }
        .interactiveDismissDisabled()
    }
}
