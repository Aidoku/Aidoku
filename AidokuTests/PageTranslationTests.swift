@testable import Aidoku
import Testing
import UIKit

struct PageTranslationTests {
    @Test func separateBubblesAndOrderLines() {
        let blocks = PageTextRecognition.group([
            .init(text: "there", rect: CGRect(x: 14, y: 26, width: 50, height: 12)),
            .init(text: "Hi", rect: CGRect(x: 90, y: 10, width: 20, height: 12)),
            .init(text: "Hello", rect: CGRect(x: 10, y: 10, width: 60, height: 12)),
            .init(text: "世界", rect: CGRect(x: 10, y: 100, width: 12, height: 44)),
            .init(text: "你好", rect: CGRect(x: 26, y: 100, width: 12, height: 44))
        ])
        #expect(blocks.map(\.text) == ["Hello there", "Hi", "你好世界"])
        #expect(blocks.first?.rect == CGRect(x: 10, y: 10, width: 60, height: 28))
    }

    @Test func verticalBalloons() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let page = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
            for x in [50, 120] {
                UIColor.white.setFill()
                context.fill(CGRect(x: x, y: 50, width: 68, height: 150))
                UIColor.black.setFill()
                for y in stride(from: 70, through: 170, by: 20) {
                    for column in [x + 12, x + 39] {
                        context.fill(CGRect(x: column, y: y, width: 13, height: 9))
                    }
                }
            }
        }
        let bitmap = try #require(page.cgImage)
        let regions = PageBubbleRegions.detect(in: bitmap)
        #expect(regions.count == 2)
        let lines = [50, 120].flatMap { x in
            [
                PageTextBlock(text: "三四", rect: CGRect(x: x + 39, y: 126, width: 13, height: 53)),
                PageTextBlock(text: "五六", rect: CGRect(x: x + 12, y: 70, width: 13, height: 109)),
                PageTextBlock(text: "一二", rect: CGRect(x: x + 39, y: 70, width: 13, height: 53))
            ]
        }
        let blocks = try await PageTextRecognition.groupBubbles(lines, regions: regions, in: bitmap, source: "ja")
        #expect(blocks.map(\.text) == ["一二三四五六", "一二三四五六"])
        let first = try #require(blocks.first)
        let last = try #require(blocks.last)
        #expect(first.rect.maxX < last.rect.minX)
    }

    @MainActor
    @Test func sparseBubbleUsesEmptySpace() throws {
        let size = CGSize(width: 390, height: 550)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: 80, y: 50, width: 38, height: 88)).fill()
            UIColor.black.setFill()
            for y in [88, 94, 100] {
                for x in [96, 101] { context.fill(CGRect(x: x, y: y, width: 2, height: 2)) }
            }
        }
        let bitmap = try #require(image.cgImage)
        let regions = PageBubbleRegions.detect(in: bitmap, includingSparse: true)
        let region = try #require(regions.first)
        let original = PageTextBlock(text: "a", rect: region.ink)
        let blocks = PageTextRecognition.layout([original], in: regions)
        let inside = try #require(blocks.first?.interior)
        #expect(region.bounds.contains(inside))
        #expect(inside.height > region.ink.height * 2)
        #expect(PageTextRecognition.layout([original, original], in: regions).allSatisfy { $0.interior == nil })
        let scale = CGAffineTransform(scaleX: 1 / CGFloat(bitmap.width), y: 1 / CGFloat(bitmap.height))
        let block = PageTextBlock(text: "a", rect: region.ink.applying(scale), interior: inside.applying(scale))
        let view = UIImageView(image: image)
        let overlay = PageTranslationOverlay(imageView: view, blocks: [block], translations: [""], config: .init())
        overlay.reveal("今天一起去散步吧", at: 0)
        overlay.layoutIfNeeded()
        let label = try #require(overlay.subviews.first as? UILabel)
        #expect(label.font.pointSize >= 9)
        #expect(label.sizeThatFits(.init(width: label.bounds.width, height: 1000)).height <= label.bounds.height)
        let displayed = region.bounds.applying(scale).applying(.init(scaleX: size.width, y: size.height))
        #expect(displayed.contains(label.frame))
    }

    @Test func separateProfileHeadingsAndParagraphs() throws {
        func row(_ text: String, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> PageTextBlock {
            .init(text: text, rect: CGRect(x: 10, y: y, width: width, height: height))
        }
        let lines = [
            row("みな", 10, 40, 20), row("美奈", 34, 100, 43),
            row("First", 80, 210, 24), row("paragraph", 103, 200, 24),
            row("Next", 144, 220, 24), row("paragraph", 166, 185, 24),
            row("太郎", 210, 100, 43), row("Third", 257, 200, 24), row("paragraph", 280, 220, 24)
        ]
        let result = try #require(PageTextRecognition.document(lines, width: 400))
        #expect(result.map(\.style) == [.reading, .heading, .paragraph, .paragraph, .heading, .paragraph])
        #expect(result.map(\.text) == ["みな", "美奈", "First paragraph", "Next paragraph", "太郎", "Third paragraph"])
        #expect(PageTextRecognition.document(Array(lines.prefix(3)), width: 400) == nil)
    }

    @MainActor
    @Test func verticalColumnsAndLatinFallback() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 390, height: 600)).image { _ in }
        let view = UIImageView(image: image)
        let block = PageTextBlock(text: "Hi", rect: CGRect(x: 0.2, y: 0.3, width: 0.02, height: 0.12),
                                  interior: CGRect(x: 0.18, y: 0.31, width: 0.063, height: 0.10))
        let overlay = PageTranslationOverlay(imageView: view, blocks: [block], translations: [""], config: .init())
        let label = try #require(overlay.subviews.first as? DialogueLabel)
        #expect(label.maskLayer.isHidden)
        overlay.reveal("我们今天一起去散步吧", at: 0)
        overlay.layoutIfNeeded()
        #expect(label.columns == 2)
        #expect(label.font.pointSize >= 10)
        #expect(label.maskLayer.frame.height > label.frame.height)
        #expect(label.sizeThatFits(label.bounds.size).height <= label.bounds.height + 0.01)
        overlay.reveal("Good morning", at: 0)
        overlay.layoutIfNeeded()
        #expect(label.columns == 0)
    }

    @Test func reorderAndValidateResponse() throws {
        let fence = String(repeating: "\u{60}", count: 3)
        let reply = fence + "json\n" + #"{"1":" 世界 ", "0":"你好"}"# + "\n" + fence
        #expect(try PageTranslationService.parse(reply, count: 2) == ["你好", "世界"])
        for invalid in ["", "{}", #"{"0":"ok"}"#, #"{"0":"ok","1":" "}"#, #"{"0":"ok","2":"wrong"}"#] {
            #expect(throws: PageTranslationError.response) {
                try PageTranslationService.parse(invalid, count: 2)
            }
        }
    }

    @Test func textOnlyChatCompletion() throws {
        var config = PageTranslationConfig(provider: .api, source: "ja", model: "example-model")
        let lines = ["1 + 2 = ?", "雪\n\"山\""]
        let prompt = try PageTranslationService.prompt(lines, config: config)
        let request = try PageTranslationService.request(prompt: prompt, config: config, apiKey: "dummy")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer dummy")
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(json.keys) == ["messages", "model"])
        #expect(json["model"] as? String == config.model)
        #expect(json["messages"] as? [[String: String]] == [["role": "user", "content": prompt]])
        #expect(!prompt.contains("dummy"))
        let reply = Data(#"{"choices":[{"message":{"content":"{\"0\":\"你好\",\"1\":\"世界\"}"}}]}"#.utf8)
        let content = try PageTranslationService.content(reply, status: 200)
        #expect(try PageTranslationService.parse(content, count: 2) == ["你好", "世界"])
        #expect(throws: PageTranslationService.HTTPError.self) { try PageTranslationService.content(reply, status: 429) }
        #expect(throws: PageTranslationError.response) { try PageTranslationService.content(Data(), status: 200) }
        for endpoint in ["http://example.com", "https://user@example.com", "https://example.com/?key=value", ""] {
            config.endpoint = endpoint
            #expect(throws: PageTranslationError.configuration) { try config.validate() }
        }
    }

    @Test func simulatedRemoteTranslation() async throws {
        let config = PageTranslationConfig(provider: .api, endpoint: "https://example.invalid/v1/chat/completions", model: "test")
        let options = URLSessionConfiguration.ephemeral
        options.protocolClasses = [TranslationResponseStub.self]
        let values = try await PageTranslationService.translate(["Hello", "World"], config: config, options: options)
        #expect(values == ["你好", "世界"])
    }

    @MainActor
    @Test func shortcutRoundTrip() async throws {
        let bridge = TranslationShortcut(timeoutNanoseconds: 2_000_000_000)
        let prompt = "A+B & \\ 你好？"
        let reply = try await bridge.run(name: "模型 & AI", prompt: prompt) { url in
            let items = url.queryParameters
            #expect(items?["text"] == prompt)
            #expect(items?["x-success"]?.hasPrefix("aidoku://translation/") == true)
            guard let callback = items?["x-success"],
                  let success = URL(string: callback + "?result=Hello%20world"), success.host == "translation" else { return false }
            bridge.handle(URL(string: "aidoku://translation/\(UUID().uuidString)/success?result=ignored")!)
            bridge.handle(success)
            bridge.handle(success)
            return true
        }
        #expect(reply == "Hello world")
        await #expect(throws: PageTranslationError.shortcut) {
            try await bridge.run(name: "missing", prompt: prompt) { _ in false }
        }
        await #expect(throws: CancellationError.self) {
            try await bridge.run(name: "cancel", prompt: prompt) { url in
                let items = url.queryParameters
                guard let callback = items?["x-cancel"],
                      let cancel = URL(string: callback) else { return false }
                bridge.handle(cancel)
                return true
            }
        }
    }

    @MainActor
    @Test func overlayTracksLetterboxingAndReload() throws {
        let page = ReaderPageView(temporaryPageStore: ReaderTemporaryPageStore())
        let image = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image { _ in }
        page.setPageImage(image)
        let view = page.imageView
        view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        let block = PageTextBlock(text: "Hi", rect: CGRect(x: 0.2, y: 0.1, width: 0.4, height: 0.2))
        let overlay = PageTranslationOverlay(imageView: view, blocks: [block], translations: ["你好"], config: .init())
        overlay.layoutIfNeeded()
        let label = try #require(overlay.subviews.first as? UILabel)
        #expect(label.text == "你好")
        #expect(abs(label.center.x - 120) < 0.01 && abs(label.center.y - 105) < 0.01)
        #expect(!overlay.isUserInteractionEnabled)
        view.bounds.size = CGSize(width: 200, height: 100)
        overlay.layoutIfNeeded()
        #expect(abs(label.center.x - 80) < 0.01 && abs(label.center.y - 20) < 0.01)
        #expect(view.image === image)
        page.setPageImage(nil)
        #expect(view.translationOverlay == nil)
    }
}

private final class TranslationResponseStub: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "example.invalid", request.httpMethod == "POST",
              request.value(forHTTPHeaderField: "Authorization") == nil,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let data = Data(#"{"choices":[{"message":{"content":"{\"1\":\"世界\",\"0\":\"你好\"}"}}]}"#.utf8)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
