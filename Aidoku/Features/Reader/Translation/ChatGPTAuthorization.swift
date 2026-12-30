import AuthenticationServices
import CryptoKit
import Network

struct ChatGPTAuthorization {
    static let resource = "https://api.openai.com/v1"
    static let issuer = "https://auth.openai.com"
    static let permission = "chatgpt.tokens.use.direct"
    static let dynamicClient = "dynamic_agent_client"
    let state = UUID().uuidString
    let nonce = UUID().uuidString
    let verifier = UUID().uuidString + UUID().uuidString
    let client: String?
    let host: String
    var idTokenHint: String?
    var requestConsent = false

    struct Grant {
        let client: String
        let code: String
        let redirect: String
    }

    static func allowsPlan(_ scope: String) -> Bool {
        scope.split(whereSeparator: { $0.isWhitespace }).contains(Substring(permission))
    }

    func url(redirect: String) throws -> URL {
        var components = URLComponents(string: Self.issuer + "/api/accounts/authorize")
        let digest = Data(SHA256.hash(data: Data(verifier.utf8)))
        let challenge = digest.base64EncodedString().replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
        var fields = [
            "client_id": client ?? Self.dynamicClient, "ext_agent_host_id": host,
            "response_type": "code", "redirect_uri": redirect, "resource": Self.resource,
            "scope": "openid profile email offline_access resource.invoke " + Self.permission,
            "state": state, "nonce": nonce, "code_challenge_method": "S256", "code_challenge": challenge
        ]
        if client == nil {
            fields["agent_name_hint"] = "Aidoku"
        } else if let idTokenHint {
            fields["id_token_hint"] = idTokenHint
        }
        if requestConsent { fields["prompt"] = "consent" }
        components?.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components?.url else { throw PageTranslationError.login }
        return url
    }

    func grant(request: String, redirect: String) throws -> Grant {
        let line = request.prefix(while: { !$0.isNewline }).split(separator: " ")
        guard line.count == 3, line[0] == "GET", line[1].hasPrefix("/auth/callback?"),
              let items = URLComponents(string: String(line[1]))?.queryItems,
              Set(items.map(\.name)).count == items.count else { throw PageTranslationError.login }
        let fields = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        guard fields["state"] == state, fields["iss"] == nil || fields["iss"] == Self.issuer else {
            throw PageTranslationError.login
        }
        if fields["error"] == "access_denied" { throw PageTranslationError.permission }
        guard fields["error"] == nil, let code = fields["code"], !code.isEmpty,
              let issued = fields["client_id"] ?? client, !issued.isEmpty, issued != Self.dynamicClient,
              client == nil || issued == client else { throw PageTranslationError.login }
        return Grant(client: issued, code: code, redirect: redirect)
    }
}

/// The open-source registration flow requires a temporary, loopback-only HTTP callback.
/// The system browser remains in front of the running app until it returns the grant.
@MainActor
final class ChatGPTLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var browser: ASWebAuthenticationSession?
    private var listener: NWListener?
    private var timeout: Task<Void, Never>?
    private var pending: CheckedContinuation<ChatGPTAuthorization.Grant, Error>?
    private var connections = [NWConnection]()
    private let anchor: UIWindow
    private let openBrowser: ((URL) -> Void)?

    init(anchor: UIWindow, openBrowser: ((URL) -> Void)? = nil) {
        self.openBrowser = openBrowser
        self.anchor = anchor
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor }

    func start(_ auth: ChatGPTAuthorization) async throws -> ChatGPTAuthorization.Grant {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = try NWListener(using: parameters)
        listener = server
        server.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.pending != nil else { return }
                switch state {
                    case .ready:
                        guard let port = self.listener?.port else { return self.finish(.failure(PageTranslationError.login)) }
                        self.open(auth, port: port)
                    case .failed: self.finish(.failure(PageTranslationError.login))
                    default: break
                }
            }
        }
        server.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, let port = self.listener?.port, self.connections.count < 8 else {
                    connection.cancel()
                    return
                }
                self.connections.append(connection)
                connection.start(queue: .main)
                self.read(connection, auth: auth, port: port, data: Data())
            }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                timeout = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 300_000_000_000)
                    if !Task.isCancelled { self?.finish(.failure(PageTranslationError.login)) }
                }
                server.start(queue: .main)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func open(_ auth: ChatGPTAuthorization, port: NWEndpoint.Port) {
        guard let url = try? auth.url(redirect: "http://127.0.0.1:\(port.rawValue)/auth/callback") else {
            return finish(.failure(PageTranslationError.login))
        }
        if let openBrowser { return openBrowser(url) }
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self] _, _ in
            Task { @MainActor in self?.finish(.failure(CancellationError())) }
        }
        session.presentationContextProvider = self
        browser = session
        if !session.start() { finish(.failure(PageTranslationError.login)) }
    }

    private func read(_ connection: NWConnection, auth: ChatGPTAuthorization, port: NWEndpoint.Port, data: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] chunk, _, done, error in
            Task { @MainActor in
                guard let self, self.pending != nil else { return }
                let buffer = data + (chunk ?? Data())
                if buffer.count <= 32768 && !buffer.contains(10) && !done && error == nil {
                    self.read(connection, auth: auth, port: port, data: buffer)
                    return
                }
                self.connections.removeAll { $0 === connection }
                guard let request = String(data: buffer, encoding: .utf8), request.hasPrefix("GET /auth/callback?") else {
                    connection.cancel()
                    return
                }
                let result = Result { try auth.grant(request: request, redirect: "http://127.0.0.1:\(port.rawValue)/auth/callback") }
                let response = "HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                self.finish(result)
            }
        }
    }

    private func finish(_ result: Result<ChatGPTAuthorization.Grant, Error>) {
        guard let pending else { return }
        self.pending = nil
        timeout?.cancel()
        listener?.cancel()
        listener = nil
        connections.forEach { $0.cancel() }
        connections.removeAll()
        browser?.cancel()
        browser = nil
        pending.resume(with: result)
    }
}

/// Show the failed operation and known protocol codes, never the response body or authorization URL.
struct ChatGPTRequestError: LocalizedError {
    let errorDescription: String?

    init(request: URLRequest, status: Int, data: Data) {
        let stage: String
        switch request.url?.lastPathComponent {
            case "token": stage = "PAGE_TRANSLATION_TOKEN_ERROR"
            case "jwks.json": stage = "PAGE_TRANSLATION_IDENTITY_ERROR"
            case "models": stage = "PAGE_TRANSLATION_MODELS_ERROR"
            default: stage = "PAGE_TRANSLATION_CHATGPT"
        }
        let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let code = body?["error"] as? String ?? (body?["error"] as? [String: Any])?["code"] as? String
        let known = ["invalid_grant", "invalid_client", "invalid_scope", "invalid_request", "access_denied",
                     "invalid_refresh_token", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused",
                     "chatpass_v2_scope_not_authorized", "chatpass_v2_invalid_authorization_context",
                     "subscription_sharing_invalid_user", "subscription_sharing_user_unavailable"]
        let detail = code.flatMap { known.contains($0) ? " · " + $0 : nil } ?? ""
        errorDescription = NSLocalizedString(stage) + " (HTTP " + String(status) + detail + ")"
    }
}
