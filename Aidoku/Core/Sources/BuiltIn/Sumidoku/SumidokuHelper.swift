//
//  SumidokuHelper.swift
//  Aidoku
//

import AidokuRunner
import Foundation

struct SumidokuHelper: Sendable {
    let sourceKey: String

    func authorize(request: inout URLRequest) {
        if let token = UserDefaults.standard.string(forKey: "\(sourceKey).token"), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    /// Stores a basic-login session token along with its expiry (seconds since epoch).
    func storeSession(_ response: SumidokuLoginResponse) {
        Self.storeSession(response, sourceKey: sourceKey)
    }

    static func storeSession(_ response: SumidokuLoginResponse, sourceKey: String) {
        UserDefaults.standard.setValue(response.token, forKey: "\(sourceKey).token")
        UserDefaults.standard.setValue(response.expiresAt, forKey: "\(sourceKey).token_expires_at")
    }

    func clearSession() {
        UserDefaults.standard.removeObject(forKey: "\(sourceKey).token")
        UserDefaults.standard.removeObject(forKey: "\(sourceKey).token_expires_at")
    }

    /// Renews the basic-login token if it has expired or is about to expire.
    /// Used before requests that don't go through `send` (e.g. image requests).
    func refreshSessionIfNeeded() async {
        let expiresAt = UserDefaults.standard.integer(forKey: "\(sourceKey).token_expires_at")
        guard expiresAt > 0, Date().timeIntervalSince1970 >= TimeInterval(expiresAt - 60) else { return }
        _ = await recoverAuthentication()
    }

    func getConfiguredServer() throws(SourceError) -> URL {
        guard let server = UserDefaults.standard.string(forKey: "\(sourceKey).server")?.urlWithTrailingSlash() else {
            throw SourceError.message("NO_SERVER_CONFIGURED")
        }
        return server
    }

    func getServerUrl(path: String) throws(SourceError) -> URL {
        guard let url = URL(string: path, relativeTo: try getConfiguredServer()) else {
            throw SourceError.message("INVALID_SERVER_URL")
        }
        return url
    }

    func request<T: Decodable & Sendable>(
        path: String,
        method: String = "GET",
        body: (any Encodable & Sendable)? = nil,
        retryOnUnauthorized: Bool = true
    ) async throws -> T {
        try await request(url: getServerUrl(path: path), method: method, body: body, retryOnUnauthorized: retryOnUnauthorized)
    }

    func request<T: Decodable & Sendable>(
        url: URL,
        method: String = "GET",
        body: (any Encodable & Sendable)? = nil,
        retryOnUnauthorized: Bool = true
    ) async throws -> T {
        let (data, _) = try await send(url: url, method: method, body: body, retryOnUnauthorized: retryOnUnauthorized)
        return try JSONDecoder().decode(T.self, from: data)
    }

    func send(
        path: String,
        method: String = "GET",
        body: (any Encodable & Sendable)? = nil,
        retryOnUnauthorized: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        try await send(url: getServerUrl(path: path), method: method, body: body, retryOnUnauthorized: retryOnUnauthorized)
    }

    func send(
        url: URL,
        method: String = "GET",
        body: (any Encodable & Sendable)? = nil,
        retryOnUnauthorized: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        authorize(request: &request)

        let result = try? await URLSession.shared.data(for: request)
        guard let (data, response) = result, let httpResponse = response as? HTTPURLResponse else {
            throw SourceError.networkError
        }

        if httpResponse.statusCode == 401, retryOnUnauthorized, await recoverAuthentication() {
            return try await send(url: url, method: method, body: body, retryOnUnauthorized: false)
        }

        if httpResponse.statusCode == 401 {
            throw SourceError.message("NOT_LOGGED_IN")
        }
        if httpResponse.statusCode == 404 {
            throw SourceError.missingResult
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? ""
            LogManager.logger.error("Sumidoku request \(method) \(url.path) failed (\(httpResponse.statusCode)): \(message)")
            throw SourceError.networkError
        }
        return (data, httpResponse)
    }

    private func recoverAuthentication() async -> Bool {
        guard
            let server = try? getConfiguredServer(),
            let username = UserDefaults.standard.string(forKey: "\(sourceKey).login.username"),
            let password = UserDefaults.standard.string(forKey: "\(sourceKey).login.password"),
            let response = await Self.login(server: server, username: username, password: password)
        else {
            // don't keep retrying the login on every image request if recovery fails
            UserDefaults.standard.removeObject(forKey: "\(sourceKey).token_expires_at")
            return false
        }

        storeSession(response)
        return true
    }

    static func getAuthStatus(server: URL, apiKey: String? = nil) async -> SumidokuAuthStatus? {
        guard let url = URL(string: "api/v1/auth/status", relativeTo: server) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let apiKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        guard
            let (data, response) = try? await URLSession.shared.data(for: request),
            let httpResponse = response as? HTTPURLResponse,
            (200..<300).contains(httpResponse.statusCode)
        else {
            return nil
        }
        return try? JSONDecoder().decode(SumidokuAuthStatus.self, from: data)
    }

    static func login(server: URL, username: String, password: String) async -> SumidokuLoginResponse? {
        struct LoginRequest: Encodable {
            let username: String
            let password: String
        }

        guard let url = URL(string: "api/v1/auth/login", relativeTo: server) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try? JSONEncoder().encode(LoginRequest(username: username, password: password))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        guard
            let (data, response) = try? await URLSession.shared.data(for: request),
            let httpResponse = response as? HTTPURLResponse,
            (200..<300).contains(httpResponse.statusCode)
        else {
            return nil
        }
        return try? JSONDecoder().decode(SumidokuLoginResponse.self, from: data)
    }

    static func checkApiKey(server: URL, apiKey: String) async -> Bool {
        guard let status = await getAuthStatus(server: server, apiKey: apiKey) else {
            return false
        }
        return !status.enabled || status.username != nil
    }
}
