@testable import Aidoku
import Testing
import UIKit

struct FastTranslationTests {
    @MainActor
    @Test func lunaAndConsentDefaults() throws {
        let old = PageTranslationConfig(provider: .chatGPT, chatModel: "gpt-5.6-luna")
        var config = try JSONDecoder().decode(PageTranslationConfig.self, from: JSONEncoder().encode(old))
        #expect(config.effort == "none")
        #expect(!config.warmsUp && config.previews && config.caches)
        #expect(!config.automaticallyTranslates && !config.translatesNext)
        config.automatic = true
        #expect(config.warmsUp)
        #expect(!config.translatesNext)
        config.prefetch = true
        #expect(config.translatesNext)
        #expect(try !config.preferences(planReady: false).translatesNext)
        for choice in ["none", "low", "medium", "default"] {
            config.reasoning = choice
            let request = try ChatGPTPlan.request(prompt: "Hello", model: "gpt-5.6-luna", token: "test", effort: config.effort)
            let body = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let reasoning = fields["reasoning"] as? [String: String]
            #expect(reasoning?["effort"] == (choice == "default" ? nil : choice))
        }
        config.chatModel = "other"
        config.reasoning = nil
        #expect(config.effort == nil)
        config.provider = .shortcut
        #expect(!config.translatesNext && !config.warmsUp && !config.caches)
    }

    @Test func apiStreamingOptIn() throws {
        var config = PageTranslationConfig(provider: .api, model: "test")
        for preview in [nil, true, false] {
            config.preview = preview
            let request = try PageTranslationService.request(prompt: "Hello", config: config, apiKey: "")
            let body = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(fields["stream"] as? Bool == (preview == true ? true : nil))
            #expect(fields["reasoning"] == nil)
        }
    }

    @Test func streamPreservesEscapedPunctuationAndOrder() throws {
        func delta(_ chunk: String) throws -> String {
            let data = try JSONEncoder().encode(["type": "response.output_text.delta", "delta": chunk])
            return "data: " + (try #require(String(data: data, encoding: .utf8)))
        }
        var stream = TranslationStream()
        let fragment = try stream.consume(delta(#"{"1":"你,}\""#))
        #expect(fragment.isEmpty)
        let partial = try stream.consume(delta(#"好","0":"世"#))
        #expect(partial.first?.0 == 1)
        #expect(partial.first?.1 == "你,}\"好")
        #expect(!stream.complete)
        let last = try stream.consume(delta(#"界"}"#))
        #expect(last.first?.0 == 0 && last.first?.1 == "世界")
        _ = try stream.consume(#"data: {"type":"response.completed"}"#)
        #expect(stream.complete)
        #expect(try PageTranslationService.parse(stream.output, count: 2) == ["世界", "你,}\"好"])
    }

    @Test func incompleteAndDuplicateBubblesFail() throws {
        var stream = TranslationStream()
        let line = #"data: {"type":"response.output_text.delta","delta":"{\"0\":\"OK\","}"#
        let first = try stream.consume(line)
        #expect(first.count == 1)
        #expect(throws: PageTranslationError.response) {
            _ = try stream.consume(#"data: {"type":"response.output_text.delta","delta":"\"0\":\"again\"}"}"#)
        }
        #expect(throws: PageTranslationError.response) {
            _ = try stream.consume(#"data: {"type":"response.incomplete"}"#)
        }
        #expect(!stream.complete)
    }

    @MainActor
    @Test func streamedTransportAndTruncation() async throws {
        let options = URLSessionConfiguration.ephemeral
        options.protocolClasses = [StreamingResponseStub.self]
        let session = URLSession(configuration: options)
        defer { session.invalidateAndCancel() }
        let url = try #require(URL(string: "https://example.invalid"))
        var previews: [String] = []
        let result = try await TranslationStream.read(
            session: session, request: URLRequest(url: url), chatCompletions: true
        ) { index, value in
            previews.append("\(index) \(value)")
        }
        #expect(previews == ["1 世界", "0 你好"])
        #expect(try PageTranslationService.parse(result, count: 2) == ["你好", "世界"])
        let truncated = URLRequest(url: url.appendingPathComponent("truncated"))
        await #expect(throws: PageTranslationError.response) {
            _ = try await TranslationStream.read(session: session, request: truncated, chatCompletions: true, update: nil)
        }
    }

    @Test func diskCacheScopeAndClear() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = PageTranslationConfig(provider: .chatGPT, chatModel: "gpt-5.6-luna")
        let texts = ["ab", "c"]
        let values = ["甲", "乙"]
        await TranslationCache(directory: root).store(values, texts: texts, config: config)
        let cache = TranslationCache(directory: root)
        #expect(await cache.lookup(texts, config: config) == values)
        #expect(await cache.lookup(["a", "bc"], config: config) == nil)
        var changed = config
        changed.reasoning = "low"
        #expect(await cache.lookup(texts, config: changed) == nil)
        changed = config
        changed.target = "fr"
        #expect(await cache.lookup(texts, config: changed) == nil)
        changed = config
        changed.cache = false
        #expect(await cache.lookup(texts, config: changed) == nil)
        try await cache.clear()
        await cache.store(["甲"], texts: texts, config: config)
        #expect(await cache.lookup(texts, config: config) == nil)
    }

    @MainActor
    @Test func partialOverlayLeavesOtherBubblesVisible() throws {
        let size = CGSize(width: 180, height: 250)
        let view = UIImageView(image: UIGraphicsImageRenderer(size: size).image { _ in })
        let blocks = [0.1, 0.5].map { PageTextBlock(text: "Hi", rect: CGRect(x: 0.2, y: $0, width: 0.4, height: 0.2)) }
        let overlay = PageTranslationOverlay(imageView: view, blocks: blocks, translations: ["", ""], config: .init())
        overlay.reveal("你好", at: 1)
        overlay.layoutIfNeeded()
        let labels = overlay.subviews.compactMap { $0 as? UILabel }
        #expect(labels[0].isHidden)
        #expect(!labels[1].isHidden && !labels[1].frame.isEmpty)
        #expect(labels[1].text == "你好")
    }
}

private final class StreamingResponseStub: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "example.invalid",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                             headerFields: ["Content-Type": "text/event-stream"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let lines = [
            #"data: {"choices":[{"delta":{"content":"{\"1\":\"世界\","}}]}"#,
            #"data: {"choices":[{"delta":{"content":"\"0\":\"你好\"}"}}]}"#
        ]
        for line in lines {
            client?.urlProtocol(self, didLoad: Data((line + "\n\n").utf8))
        }
        if url.lastPathComponent != "truncated" {
            client?.urlProtocol(self, didLoad: Data("data: [DONE]\n\n".utf8))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct TranslationEnergyTests {
    @Test func adaptiveWork() {
        let normal = TranslationWorkPolicy(interval: 1, thermal: .nominal, lowPower: false)
        let rapid = TranslationWorkPolicy(interval: 0.14, thermal: .nominal, lowPower: false)
        let slow = TranslationWorkPolicy(interval: 3, thermal: .nominal, lowPower: false)
        #expect(normal.automaticDelay == 200 && normal.nextDelay == 450)
        #expect(rapid.warmupDelay == 420 && rapid.automaticDelay == 460 && rapid.nextDelay == 1400)
        #expect(slow.nextDelay == 800)
        for state in [ProcessInfo.ThermalState.nominal, .fair, .serious, .critical] {
            let policy = TranslationWorkPolicy(interval: 1, thermal: state, lowPower: state == .nominal)
            #expect(policy.nextDelay == nil && policy.warmupDelay == nil)
            #expect(policy.automaticDelay == (state == .critical ? nil : 650))
        }
        var config = PageTranslationConfig(provider: .api)
        config.warmup = true
        #expect(config.warmsUp && !config.automaticallyTranslates)
        config.warmup = false
        config.automatic = true
        #expect(!config.warmsUp)
    }

    @MainActor
    @Test func recognitionPersistence() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10))
        let image = renderer.image { _ in }
        let other = renderer.image { ctx in ctx.fill(CGRect(x: 0, y: 0, width: 5, height: 5)) }
        let box = CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.5)
        let blocks = [PageTextBlock(text: "Sample", rect: box, interior: box, style: .heading, alternatives: [box])]
        let first = PageRecognitionStore(root: root)
        _ = try await first.recognize(image, source: "ja", diskCache: true) { blocks }
        let reopened = PageRecognitionStore(root: root)
        let copy = UIImage(cgImage: try #require(image.cgImage))
        let hit = try await reopened.recognize(copy, source: "ja", diskCache: true) { [] }
        #expect(hit == blocks)
        let disabled = try await reopened.recognize(copy, source: "ja", diskCache: false) { [] }
        let changed = try await reopened.recognize(other, source: "ja", diskCache: true) { [] }
        let language = try await reopened.recognize(image, source: "en", diskCache: true) { [] }
        #expect(disabled.isEmpty && changed.isEmpty && language.isEmpty)
        try await reopened.clear()
        let cleared = try await first.recognize(image, source: "ja", diskCache: true) { [] }
        #expect(cleared.isEmpty)
    }

    private actor Activity {
        var peak = 0
        var running = 0

        func run() async throws -> [PageTextBlock] {
            running += 1
            defer { running -= 1 }
            peak = max(peak, running)
            try await Task.sleep(nanoseconds: 20_000_000)
            return []
        }
    }

    @Test func serialRecognition() async throws {
        let store = PageRecognitionStore()
        let activity = Activity()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    _ = try await store.recognize(UIImage(), source: "", diskCache: false) {
                        try await activity.run()
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(await activity.peak == 1)
    }
}

struct GeminiTranslationTests {
    @Test func pinnedEndpointAndModel() throws {
        var config = PageTranslationConfig(provider: .gemini, endpoint: "https://example.invalid/v1/chat/completions",
                                           hasAPIKey: true, model: "custom", automatic: true, prefetch: true)
        let saved = try config.preferences(planReady: false)
        #expect(saved.automaticallyTranslates && saved.translatesNext && saved.previews)
        let request = try PageTranslationService.request(prompt: "test", config: saved, apiKey: "fixture")
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["model"] as? String == "gemini-3.1-flash-lite")
        #expect(body["stream"] as? Bool == true)
        #expect(throws: PageTranslationError.geminiKey) {
            try PageTranslationService.request(prompt: "test", config: saved, apiKey: "")
        }
        config.geminiModel = "another"
        config.preview = false
        #expect(TranslationCache.key(["test"], config: config) != TranslationCache.key(["test"], config: saved))
        let plain = try PageTranslationService.request(prompt: "test", config: config, apiKey: "fixture")
        let plainData = try #require(plain.httpBody)
        let payload = try #require(JSONSerialization.jsonObject(with: plainData) as? [String: Any])
        #expect(payload["model"] as? String == "another")
        #expect(payload["stream"] == nil)
        config.geminiModel = " "
        #expect(throws: PageTranslationError.configuration) { try config.validate() }
        config.provider = .api
        #expect(config.remoteModel == "custom" && config.remoteEndpoint == config.endpoint)
        #expect(config.hasAPIKey)
    }

    @Test func independentCredentials() throws {
        let endpoint = PageTranslationConfig.geminiEndpoint
        let first = UUID().uuidString
        let second = UUID().uuidString
        defer {
            try? TranslationCredential.store("", endpoint: endpoint, account: first)
            try? TranslationCredential.store("", endpoint: endpoint, account: second)
        }
        try TranslationCredential.store("first", endpoint: endpoint, account: first)
        try TranslationCredential.store("second", endpoint: endpoint, account: second)
        #expect(try TranslationCredential.read(endpoint: endpoint, account: first) == "first")
        #expect(try TranslationCredential.read(endpoint: "https://example.invalid", account: first).isEmpty)
        try TranslationCredential.store("", endpoint: endpoint, account: first)
        #expect(try TranslationCredential.read(endpoint: endpoint, account: second) == "second")
    }
}
