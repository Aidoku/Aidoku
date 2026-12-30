import SwiftUI

@MainActor
final class ChatGPTPlan: ObservableObject {
    static let shared = ChatGPTPlan()
    static let usage = URL(string: "https://chatgpt.com/settings/usage")!
    typealias Auth = ChatGPTAuthorization

    struct Model: Decodable {
        let slug: String
        let display_name: String
        let visibility: String?
    }

    private struct Catalog: Decodable { let models: [Model] }

    private struct Tokens: Decodable {
        let token_type: String
        let access_token: String
        let refresh_token: String?
        let expires_in: TimeInterval
        let id_token: String?
        let scope: String?
    }

    private struct Credentials: Codable {
        let subject: String
        let idToken: String?
        let client: String
        let access: String
        let refresh: String?
        let scope: String
        let expiry: Date
        var permitted: Bool { ChatGPTAuthorization.allowsPlan(scope) }
    }

    @Published private(set) var connected = false
    @Published private(set) var permitted = false
    @Published private(set) var canReauthorize = UserDefaults.standard.string(forKey: "PageTranslation.chatGPTClient") != nil
    @Published private(set) var busy = false
    @Published private(set) var models = [Model]()
    @Published var error: String?
    private var refreshTask: Task<Credentials, Error>?
    private let account = "chatGPT"
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 90
        return URLSession(configuration: config, delegate: TranslationRedirectPolicy(), delegateQueue: nil)
    }()

    private func credentials() throws -> Credentials {
        guard let data = try TranslationCredential.data(account: account),
              let record = try? JSONDecoder().decode(Credentials.self, from: data)
        else { throw PageTranslationError.login }
        return record
    }

    private func save(_ credentials: Credentials) throws {
        try TranslationCredential.write(JSONEncoder().encode(credentials), account: account)
        connected = true
        permitted = credentials.permitted
    }

    func signIn(anchor: UIWindow) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            if let refreshTask { _ = try? await refreshTask.value }
            let stored = try? credentials()
            let defaults = UserDefaults.standard
            let hostKey = "PageTranslation.chatGPTHost"
            let clientKey = "PageTranslation.chatGPTClient"
            let host = defaults.string(forKey: hostKey) ?? "urn:uuid:" + UUID().uuidString.lowercased()
            defaults.set(host, forKey: hostKey)
            var auth = Auth(client: stored?.client ?? defaults.string(forKey: clientKey), host: host, idTokenHint: stored?.idToken)
            auth.requestConsent = canReauthorize
            let grant: Auth.Grant
            do {
                grant = try await ChatGPTLogin(anchor: anchor).start(auth)
            } catch PageTranslationError.login {
                throw PageTranslationError.callback
            } catch PageTranslationError.permission {
                canReauthorize = true
                throw PageTranslationError.permission
            }
            canReauthorize = true
            defaults.set(grant.client, forKey: clientKey)
            let record = try await exchange([
                "grant_type": "authorization_code", "client_id": grant.client, "code": grant.code,
                "redirect_uri": grant.redirect, "code_verifier": auth.verifier, "resource": Auth.resource
            ], previous: stored, nonce: auth.nonce)
            try save(record)
            models = []
            guard permitted else { throw PageTranslationError.permission }
            try await loadModels()
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        models = []
        do {
            connected = false
            permitted = false
            guard try TranslationCredential.data(account: account) != nil else { return }
            let record = try credentials()
            connected = true
            canReauthorize = true
            permitted = record.permitted
            guard permitted else { throw PageTranslationError.permission }
            try await loadModels()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func signOut() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        if let refreshTask { _ = try? await refreshTask.value }
        let record = try? credentials()
        do {
            try TranslationCredential.write(nil, account: account)
        } catch {
            self.error = error.localizedDescription
            return
        }
        connected = false
        permitted = false
        canReauthorize = false
        var config = PageTranslationConfig.current
        if config.provider == .chatGPT {
            config.automatic = false
            try? config.save(apiKey: "")
        }
        models = []
        error = nil
        guard let record, let refresh = record.refresh, !refresh.isEmpty else { return }
        let request = Self.form("revoke", [
            "token": refresh, "token_type_hint": "refresh_token", "client_id": record.client
        ])
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 800_000_000) }
            if (try? await data(request)) != nil { return }
        }
        error = PageTranslationError.revoke.localizedDescription
    }

    private func exchange(_ fields: [String: String], previous: Credentials?, nonce: String?) async throws -> Credentials {
        let result = try await data(Self.form("token", fields))
        guard let client = fields["client_id"], let tokens = try? JSONDecoder().decode(Tokens.self, from: result),
              tokens.token_type.lowercased() == "bearer", !tokens.access_token.isEmpty,
              tokens.expires_in > 0 else { throw PageTranslationError.token }
        // Only refresh may inherit an existing grant. A fresh login must grant permission explicitly.
        let scope = tokens.scope ?? (nonce == nil ? previous?.scope : nil) ?? ""
        var subject = previous?.subject
        if let jwt = tokens.id_token {
            let keys = try await data(URLRequest(url: URL(string: Auth.issuer + "/.well-known/jwks.json")!))
            do {
                subject = try ChatGPTIdentity.verify(jwt, keys: keys, client: client, nonce: nonce)
            } catch {
                throw PageTranslationError.identity
            }
        } else if nonce != nil {
            throw PageTranslationError.identity
        }
        guard let subject, previous == nil || subject == previous?.subject else { throw PageTranslationError.identity }
        return Credentials(
            subject: subject, idToken: tokens.id_token ?? previous?.idToken, client: client,
            access: tokens.access_token, refresh: tokens.refresh_token ?? (nonce == nil ? previous?.refresh : nil), scope: scope,
            expiry: Date().addingTimeInterval(tokens.expires_in)
        )
    }

    private func accessToken() async throws -> String {
        if let refreshTask { return try await refreshTask.value.access }
        let record = try credentials()
        guard record.permitted else { throw PageTranslationError.permission }
        if record.expiry.timeIntervalSinceNow > 60 { return record.access }
        guard let refresh = record.refresh, !refresh.isEmpty else { throw PageTranslationError.login }
        let task = Task {
            let renewed = try await exchange([
                "grant_type": "refresh_token", "refresh_token": refresh,
                "client_id": record.client, "resource": Auth.resource
            ], previous: record, nonce: nil)
            try save(renewed)
            guard renewed.permitted else {
                models = []
                throw PageTranslationError.permission
            }
            return renewed
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value.access
    }

    private static func form(_ route: String, _ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: Auth.issuer + "/api/accounts/oauth/" + route)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var parts = URLComponents()
        parts.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        return request
    }

    private func data(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 429 { throw PageTranslationError.usage }
        guard (200..<300).contains(status) else {
            throw ChatGPTRequestError(request: request, status: status, data: data)
        }
        return data
    }

    private func loadModels() async throws {
        var request = URLRequest(url: URL(string: Auth.resource + "/models")!)
        request.setValue("Bearer " + (try await accessToken()), forHTTPHeaderField: "Authorization")
        let result = try await data(request)
        guard let catalog = try? JSONDecoder().decode(Catalog.self, from: result) else { throw PageTranslationError.models }
        models = catalog.models.filter { $0.visibility == "list" && !$0.slug.isEmpty }
        guard !models.isEmpty else { throw PageTranslationError.models }
    }

    func translate(_ prompt: String, model: String) async throws -> String {
        let token = try await accessToken()
        try Task.checkCancellation()
        let request = try Self.request(prompt: prompt, model: model, token: token)
        return try Self.content(try await data(request))
    }

    static func request(prompt: String, model: String, token: String) throws -> URLRequest {
        var request = URLRequest(url: URL(string: Auth.resource + "/responses")!)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "input": [["role": "user", "content": prompt]], "store": false, "stream": true
        ])
        return request
    }

    // A transport success can still end with an incomplete or failed Responses event.
    static func content(_ data: Data) throws -> String {
        struct Event: Decodable {
            let type: String
            let delta: String?
        }
        guard let stream = String(data: data, encoding: .utf8) else { throw PageTranslationError.response }
        var output = ""
        for line in stream.split(whereSeparator: \.isNewline) where line.hasPrefix("data:") {
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let event = try? JSONDecoder().decode(Event.self, from: Data(payload.utf8)) else {
                throw PageTranslationError.response
            }
            switch event.type {
                case "response.output_text.delta": output += event.delta ?? ""
                case "response.completed": return output
                case "error", "response.failed", "response.incomplete": throw PageTranslationError.response
                default: break
            }
        }
        throw PageTranslationError.response
    }
}
