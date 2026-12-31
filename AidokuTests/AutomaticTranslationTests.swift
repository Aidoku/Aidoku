@testable import Aidoku
import AidokuRunner
import Security
import Testing
import UIKit

struct AutomaticTranslationTests {
    @Test func saveBeforePlanIsReady() throws {
        let selected = PageTranslationConfig(provider: .chatGPT, source: "ja", target: "en", automatic: true, chatModel: "old")
        let pending = try selected.preferences(planReady: false)
        #expect(pending.provider == .chatGPT)
        #expect(pending.source == "ja" && pending.target == "en")
        #expect(!pending.automaticallyTranslates)
        #expect(pending.chatModel == nil)
        #expect(throws: PageTranslationError.login) { try pending.validate() }
        #expect(try selected.preferences(planReady: true) == selected)
        var api = selected
        api.provider = .api
        #expect(throws: PageTranslationError.configuration) { try api.preferences(planReady: false) }
    }

    @Test func explicitConsentAndScope() throws {
        var auth = ChatGPTAuthorization(client: "known", host: "sample")
        let callback = "http://127.0.0.1:1234/auth/callback"
        #expect(try auth.url(redirect: callback).queryParameters?["prompt"] == nil)
        auth.requestConsent = true
        #expect(try auth.url(redirect: callback).queryParameters?["prompt"] == "consent")
        let denied = "GET /auth/callback?state=\(auth.state)&error=access_denied HTTP/1.1"
        #expect(throws: PageTranslationError.permission) { try auth.grant(request: denied, redirect: callback) }
        #expect(!ChatGPTAuthorization.allowsPlan(""))
        #expect(!ChatGPTAuthorization.allowsPlan("openid chatgpt.tokens.use.direct.extra"))
        #expect(ChatGPTAuthorization.allowsPlan("openid chatgpt.tokens.use.direct offline_access"))
    }

    @Test func safeAuthorizationErrors() throws {
        let url = try #require(URL(string: ChatGPTAuthorization.issuer + "/api/accounts/oauth/token"))
        let body = Data(#"{"error":"invalid_grant","error_description":"private-content"}"#.utf8)
        let error = ChatGPTRequestError(request: URLRequest(url: url), status: 400, data: body)
        #expect(error.localizedDescription.contains("400"))
        #expect(error.localizedDescription.contains("invalid_grant"))
        #expect(!error.localizedDescription.contains("private-content"))
        let unknown = Data(#"{"error":{"code":"private-content"}}"#.utf8)
        let other = ChatGPTRequestError(request: URLRequest(url: url), status: 403, data: unknown)
        #expect(!other.localizedDescription.contains("private-content"))
    }

    @Test func savedConfigurations() throws {
        let old = PageTranslationConfig(provider: .api, model: "saved")
        let json = try JSONEncoder().encode(old)
        var config = try JSONDecoder().decode(PageTranslationConfig.self, from: json)
        #expect(config.model == "saved")
        #expect(!config.automaticallyTranslates)
        config.automatic = true
        #expect(config.automaticallyTranslates)
        config.provider = .shortcut
        #expect(!config.automaticallyTranslates)
        config.provider = .chatGPT
        #expect(throws: PageTranslationError.login) { try config.validate() }
        config.chatModel = "test-model"
        try config.validate()
        #expect(config.automaticallyTranslates)
        config.provider = .device
        #expect(config.automaticallyTranslates)
    }

    @MainActor
    @Test func readerTogglePreservesSavedService() throws {
        let key = "PageTranslation.configuration"
        let defaults = UserDefaults.standard
        let previous = defaults.data(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        for provider in [PageTranslationConfig.Provider.api, .chatGPT, .device] {
            var config = PageTranslationConfig(
                provider: provider, source: "ja", endpoint: "https://example.invalid/v1/chat/completions",
                hasAPIKey: true, model: "example", automatic: true, chatModel: "gpt-5.6-luna",
                reasoning: "low", preview: true, warmup: false, cache: false, prefetch: true
            )
            defaults.set(try JSONEncoder().encode(config), forKey: key)
            try PageTranslationConfig.setAutomatic(false)
            config.automatic = false
            config.prefetch = false
            #expect(PageTranslationConfig.current == config)
            try PageTranslationConfig.setAutomatic(true)
            config.automatic = true
            #expect(PageTranslationConfig.current == config)
        }
        for provider in [PageTranslationConfig.Provider.api, .chatGPT, .shortcut] {
            let config = PageTranslationConfig(provider: provider)
            defaults.set(try JSONEncoder().encode(config), forKey: key)
            #expect(throws: PageTranslationError.self) { try PageTranslationConfig.setAutomatic(true) }
            #expect(PageTranslationConfig.current == config)
        }
    }

    @MainActor
    @Test func settingsEntry() {
        let entries = Settings.settings.flatMap { setting -> [Setting] in
            if case .group(let group) = setting.value { return group.items }
            return []
        }
        #expect(entries.filter { $0.key == "Reader.pageTranslation" }.count == 1)
        #expect(SettingsView().pageContentHandler("Reader.pageTranslation") != nil)
    }

    @Test func authorizationContract() throws {
        let redirect = "http://127.0.0.1:12489/auth/callback"
        let auth = ChatGPTAuthorization(client: nil, host: "urn:uuid:" + UUID().uuidString)
        let fields = try #require(auth.url(redirect: redirect).queryParameters)
        #expect(fields["code_challenge_method"] == "S256")
        #expect(fields["code_challenge"]?.count == 43)
        #expect(fields["client_id"] == "dynamic_agent_client")
        #expect(fields["agent_name_hint"] == "Aidoku")
        #expect(fields["scope"]?.contains("chatgpt.tokens.use.direct") == true)
        #expect(fields["redirect_uri"] == redirect)
        #expect(fields["code_verifier"] == nil)
        let prefix = "GET /auth/callback?code=test&state="
        for query in ["other&client_id=new", auth.state, "\(auth.state)&client_id=dynamic_agent_client", "\(auth.state)&state=x&client_id=y"] {
            #expect(throws: PageTranslationError.login) {
                try auth.grant(request: prefix + query + " HTTP/1.1", redirect: redirect)
            }
        }
        let again = ChatGPTAuthorization(client: "known", host: auth.host, idTokenHint: "hint")
        #expect(try again.url(redirect: redirect).queryParameters?["agent_name_hint"] == nil)
        #expect(try again.url(redirect: redirect).queryParameters?["id_token_hint"] == "hint")
        #expect(throws: PageTranslationError.login) {
            try again.grant(request: prefix + again.state + "&client_id=other HTTP/1.1", redirect: redirect)
        }
        let grant = try again.grant(request: prefix + again.state + " HTTP/1.1", redirect: redirect)
        #expect(grant.client == "known")
    }

    @Test func verifyIdentity() throws {
        func encoded(_ bytes: Data) -> String {
            bytes.base64EncodedString().replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
        }
        let attrs = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary
        let key = try #require(SecKeyCreateRandomKey(attrs, nil))
        let publicKey = try #require(SecKeyCopyPublicKey(key))
        let bytes = try #require(SecKeyCopyExternalRepresentation(publicKey, nil) as Data?)
        // Security exports the generated RSA-2048 public key as PKCS #1, with a 256-byte modulus.
        try #require(bytes.count == 270 && bytes.suffix(5) == Data([2, 3, 1, 0, 1]))
        let modulus = encoded(bytes.dropFirst(9).prefix(256))
        let keys = try JSONSerialization.data(withJSONObject: ["keys": [
            ["kid": "test", "kty": "RSA", "alg": "RS256", "use": "sig", "n": modulus, "e": "AQAB"]
        ]])
        let header = encoded(Data(#"{"kid":"test","alg":"RS256"}"#.utf8))
        func signed(audience: Any, party: String = "known") throws -> String {
            let claims = try JSONSerialization.data(withJSONObject: [
                "sub": "sample", "iss": ChatGPTAuthorization.issuer, "aud": audience, "azp": party,
                "nonce": "attempt", "exp": Date().timeIntervalSince1970 + 120
            ])
            let input = header + "." + encoded(claims)
            let signature = try #require(SecKeyCreateSignature(
                key, .rsaSignatureMessagePKCS1v15SHA256, Data(input.utf8) as CFData, nil
            ) as Data?)
            return input + "." + encoded(signature)
        }
        let jwt = try signed(audience: "known")
        #expect(try ChatGPTIdentity.verify(jwt, keys: keys, client: "known", nonce: "attempt") == "sample")
        let list = try signed(audience: ["known"])
        #expect(try ChatGPTIdentity.verify(list, keys: keys, client: "known", nonce: "attempt") == "sample")
        for invalid in try [signed(audience: ["known", "other"]), signed(audience: "known", party: "other")] {
            #expect(throws: PageTranslationError.login) {
                try ChatGPTIdentity.verify(invalid, keys: keys, client: "known", nonce: "attempt")
            }
        }
        for (client, nonce) in [("other", "attempt"), ("known", "other")] {
            #expect(throws: PageTranslationError.login) {
                try ChatGPTIdentity.verify(jwt, keys: keys, client: client, nonce: nonce)
            }
        }
    }

    @MainActor
    @Test func responsesContract() throws {
        let request = try ChatGPTPlan.request(prompt: "Hello", model: "test", token: "dummy")
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["stream"] as? Bool == true)
        #expect(json["store"] as? Bool == false)
        #expect(json["input"] as? [[String: String]] == [["role": "user", "content": "Hello"]])
        let stream = """
        event: response.output_text.delta
        data: {"type":"response.output_text.delta","delta":"你"}

        data: {"type":"response.output_text.delta","delta":"好"}

        """
        #expect(throws: PageTranslationError.response) { try ChatGPTPlan.content(Data(stream.utf8)) }
        let completed = stream + "\ndata: {\"type\":\"response.completed\"}\n"
        #expect(try ChatGPTPlan.content(Data(completed.utf8)) == "你好")
        let failed = stream + "\ndata: {\"type\":\"response.failed\"}\n"
        #expect(throws: PageTranslationError.response) { try ChatGPTPlan.content(Data(failed.utf8)) }
    }

    @MainActor
    @Test func loopbackCallback() async throws {
        let auth = ChatGPTAuthorization(client: nil, host: "urn:uuid:" + UUID().uuidString)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let login = ChatGPTLogin(anchor: UIWindow(windowScene: scene)) { url in
            guard let redirect = url.queryParameters?["redirect_uri"],
                  let callback = URL(string: redirect + "?state=\(auth.state)&code=test&client_id=sample") else {
                Issue.record("Missing redirect")
                return
            }
            #expect(callback.host == "127.0.0.1")
            Task { _ = try? await URLSession.shared.data(from: callback) }
        }
        let task = Task { try await login.start(auth) }
        let timeout = Task {
            try await Task.sleep(nanoseconds: 8_000_000_000)
            task.cancel()
        }
        defer { timeout.cancel() }
        let grant = try await task.value
        #expect(grant.client == "sample")
        #expect(grant.code == "test")
    }
}
