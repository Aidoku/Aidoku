//
//  SumidokuSetupView.swift
//  Aidoku
//

import SwiftUI

struct SumidokuSetupView: View {
    var body: some View {
        SelfHostedSourceSetupView(
            icon: Image(.sumidoku),
            title: NSLocalizedString("SUMIDOKU_SETUP"),
            sourceName: NSLocalizedString("SUMIDOKU"),
            info: NSLocalizedString("SUMIDOKU_INFO"),
            learnMoreUrl: URL(string: "https://github.com/Sumidoku/Sumidoku"),
            sourceKeyPrefix: SumidokuSourceRunner.sourceKeyPrefix,
            useEmail: false,
            placeholderServer: "http://127.0.0.1:3000",
            checkServer: check(server:),
            logIn: logIn(name:server:username:password:),
            apiKeyLogIn: logIn(name:server:apiKey:),
            noLogIn: noLogIn(name:server:)
        )
    }

    private func check(server: String) async -> ServerCheck {
        guard
            // keep the base path when resolving API paths (servers can be hosted under a sub-path)
            let serverUrl = server.urlWithTrailingSlash(),
            let status = await SumidokuHelper.getAuthStatus(server: serverUrl)
        else {
            return ServerCheck()
        }

        if !status.enabled {
            return ServerCheck(canSkipLogin: true)
        }
        return ServerCheck(canLoginBasic: true, canLoginApiKey: true)
    }

    private func noLogIn(name: String, server: URL) async -> Bool {
        await SourceManager.shared.createCustomSource(
            .sumidoku(.init(
                name: name,
                server: server
            ))
        ) != nil
    }

    private func logIn(name: String, server: URL, username: String, password: String) async -> Bool {
        guard let response = await SumidokuHelper.login(server: server, username: username, password: password) else {
            return false
        }

        guard let key = await SourceManager.shared.createCustomSource(
            .sumidoku(.init(
                name: name,
                server: server,
                username: username,
                password: password
            ))
        ) else {
            return false
        }

        SumidokuHelper.storeSession(response, sourceKey: key)
        return true
    }

    private func logIn(name: String, server: URL, apiKey: String) async -> Bool {
        guard await SumidokuHelper.checkApiKey(server: server, apiKey: apiKey) else {
            return false
        }

        guard let key = await SourceManager.shared.createCustomSource(
            .sumidoku(.init(
                name: name,
                server: server
            ))
        ) else {
            return false
        }

        UserDefaults.standard.setValue(apiKey, forKey: "\(key).login_key")
        UserDefaults.standard.setValue(apiKey, forKey: "\(key).token")
        return true
    }
}
