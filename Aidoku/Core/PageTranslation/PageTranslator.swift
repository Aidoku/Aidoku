//
//  PageTranslator.swift
//  Aidoku
//
//  Created by atakan72 on 12/10/26.
//

import AidokuRunner
import FoundationModels
import Nuke
import Translation
import UIKit

/// Translates the text of comic pages: Vision OCR → group lines into bubbles
/// → Apple Intelligence (iOS 26+) or the Translation framework → erase and typeset.
@available(iOS 18.0, *)
@MainActor
@Observable
final class PageTranslator {
    static let shared = PageTranslator()

    /// How many pages of the chapter are translated ahead, while it's in progress.
    private(set) var progress: (done: Int, total: Int)?

    /// The language of the current chapter, and the language to translate into.
    private(set) var source = Locale.Language(identifier: "en")
    private(set) var target = PageTranslator.targetLanguage()

    /// Whether speech bubbles side by side are read from right to left (manga).
    @ObservationIgnored private var isRightToLeft = false
    /// Whether the pages are shown one below the other without gaps (webtoons), so lettering can be cut by the edge between two pages.
    @ObservationIgnored private var isContinuous = false
    /// The manga being read.
    @ObservationIgnored private var manga: MangaIdentifier?
    /// The pages of the chapters in the reader by chapter, and how to load them, for the neighbors of pages in a continuous reader.
    @ObservationIgnored private var chapterPages: [String: [Page]] = [:]
    @ObservationIgnored private var chapterSource: AidokuRunner.Source?
    @ObservationIgnored private var chapterPageStore: ReaderTemporaryPageStore?

    private let cache = NSCache<NSString, UIImage>()
    // what the cached pages are drawn from, kept for all pages since it's small, so evicted pages are only drawn again
    @ObservationIgnored private var translatedTexts: [String: TranslatedText] = [:]

    // pages are translated one at a time, newest request first, so fast page flips don't pile up work
    @ObservationIgnored private var isTranslating = false
    @ObservationIgnored private var waitingPages: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var aheadTask: Task<Void, Never>?
    // pages whose lettering is already in the language to translate into, so they aren't recognized again
    @ObservationIgnored private var untranslatedPages: Set<String> = []

    private struct TranslatedText {
        let blocks: [PageTranslationLayout.Block]
        let sourceTexts: [String]
        let translations: [String]
    }

    private struct Request {
        let id: Int
        let texts: [String]
    }

    // translation requests are handed to the session provided by `PageTranslationSessionView`
    @ObservationIgnored private var requests: AsyncStream<Request>.Continuation?
    @ObservationIgnored private var pendingRequests: [Int: CheckedContinuation<[String]?, Never>] = [:]
    @ObservationIgnored private var nextRequestId = 0
    @ObservationIgnored private var sessionId = 0
    @ObservationIgnored private var hasPromptedDownload = false
    @ObservationIgnored private var hasLoggedModelAvailability = false

    // recently translated lines, given to the language model so it knows the story so far
    @ObservationIgnored private var recentTranslations: [(source: String, target: String)] = []

    /// What pages are translated with, taken when a page's translation starts,
    /// so it isn't translated or cached for another chapter or language that was configured meanwhile.
    struct Context: Equatable {
        var source: Locale.Language
        var target: Locale.Language
        var isRightToLeft: Bool
        var isContinuous: Bool

        var sourceCode: String { source.languageCode?.identifier ?? "en" }
        var targetCode: String { target.languageCode?.identifier ?? "en" }
    }

    var context: Context {
        Context(source: source, target: target, isRightToLeft: isRightToLeft, isContinuous: isContinuous)
    }

    init() {
        cache.totalCostLimit = 40 * 1024 * 1024
    }

    /// Sets the manga, language and reading mode of the chapter being read. Chapters without a language are taken as English.
    func configure(manga: MangaIdentifier, language: String?, readingMode: ReadingMode) {
        let source = Self.language(language)
        let target = Self.targetLanguage()
        let isRightToLeft = readingMode == .rtl
        let isContinuous = readingMode == .webtoon || readingMode == .continuous
        if source != self.source || target != self.target || isRightToLeft != self.isRightToLeft || isContinuous != self.isContinuous {
            cache.removeAllObjects()
            translatedTexts.removeAll()
            untranslatedPages.removeAll()
        }
        if manga != self.manga {
            chapterPages.removeAll()
            translatedTexts.removeAll()
        }
        self.manga = manga
        self.source = source
        self.target = target
        self.isRightToLeft = isRightToLeft
        self.isContinuous = isContinuous
    }

    /// The language chosen to translate into, or else the app's language.
    private nonisolated static func targetLanguage() -> Locale.Language {
        let code = AppSettings.reader.translationLanguage.get()
        return Locale.Language(identifier: code.isEmpty ? Bundle.main.preferredLocalizations.first ?? "en" : code)
    }

    static func language(_ code: String?) -> Locale.Language {
        Locale.Language(identifier: code.flatMap { $0 == "multi" ? nil : $0 } ?? "en")
    }

    /// Cache key for a displayed page image. Page indices aren't reliable (often 0), so use the image source.
    static func cacheKey(page: Page, image: UIImage, language: Locale.Language) -> String {
        let source = page.imageURL
            ?? page.base64.map { String($0.hashValue) }
            ?? String(ObjectIdentifier(image).hashValue)
        // in pixels, like the recognized text, since processed images can have another scale at the same size
        let size = "\(image.size.width * image.scale)x\(image.size.height * image.scale)"
        return "\(language.minimalIdentifier)|\(page.chapterId)|\(page.zipURL ?? "")|\(source)|\(size)"
    }

    /// Returns the translated page, or nil if it couldn't be translated (the original should be shown).
    func translate(_ image: UIImage, page: Page) async -> UIImage? {
        let translated = await translatedImage(image, page: page)
        translated?.pageTranslationOriginal = image
        return translated
    }

    private func translatedImage(_ image: UIImage, page: Page) async -> UIImage? {
        let context = context
        let key = Self.cacheKey(page: page, image: image, language: context.target)
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        guard
            image.imageOrientation == .up,
            image.cgImage != nil,
            context.sourceCode != context.targetCode,
            !untranslatedPages.contains(key)
        else { return nil }

        await waitForTurn()
        defer { finishTurn() }
        // the page may have been flipped past or translated by another request in the meantime
        guard !Task.isCancelled else { return nil }
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }

        // once started, finish the page even if it's scrolled away or shown again,
        // so the work isn't thrown away and the result is cached for when it's shown
        return await Task {
            await self.translateUncached(image, key: key, page: page, context: context)
        }.value
    }

    private func translateUncached(_ image: UIImage, key: String, page: Page, context: Context) async -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }

        // a page recognized without its neighbors isn't cached, so it's recognized again once they're known
        var isComplete = true
        let text: TranslatedText
        if let translatedText = translatedTexts[key] {
            text = translatedText
        } else {
            var neighbors = PageNeighbors()
            if context.isContinuous {
                if let found = await self.neighbors(of: page) {
                    neighbors = found
                } else {
                    isComplete = false
                }
            }
            let blocks = await Self.recognizeBlocks(
                in: cgImage,
                neighbors: neighbors,
                language: context.source,
                isRightToLeft: context.isRightToLeft
            )
            guard !blocks.isEmpty else { return nil }

            let texts = blocks.map(\.sourceText)
            // chapters without a language (or of sources with several) are taken as English, but may be in the language to translate into
            guard !Self.isWritten(in: context.target, texts) else {
                untranslatedPages.insert(key)
                return nil
            }
            guard let translations = await translateTexts(texts, context: context), translations.count == blocks.count else { return nil }
            text = TranslatedText(blocks: blocks, sourceTexts: texts, translations: translations)
            // pages without a source are keyed by their image, whose address can be reused once it's released
            if isComplete, context == self.context, page.imageURL != nil || page.base64 != nil {
                translatedTexts[key] = text
            }
        }

        let locale = Locale(identifier: context.target.maximalIdentifier)
        // erasing and drawing go through every pixel, which mustn't block the main actor
        let rendered = await Task.detached(priority: .userInitiated) {
            Self.render(cgImage, blocks: text.blocks, sourceTexts: text.sourceTexts, translations: text.translations, locale: locale)
        }.value
        guard let rendered else { return nil }
        let result = UIImage(cgImage: rendered, scale: image.scale, orientation: .up)

        // not cached if the reader shows another chapter or reading mode meanwhile
        if isComplete, context == self.context {
            // the original stays alive with it
            cache.setObject(result, forKey: key as NSString, cost: 2 * cgImage.bytesPerRow * cgImage.height)
        }
        return result
    }

    /// Translates the pages of the chapter being read in order, so they're ready when shown.
    func translateAhead(_ pages: [Page], source: AidokuRunner.Source?, pageStore: ReaderTemporaryPageStore) {
        stopTranslatingAhead()
        register(pages)
        chapterSource = source
        chapterPageStore = pageStore
        let pages = pages.filter { $0.type == .imagePage && !$0.isTextPage && $0.imageURL != nil }
        guard
            AppSettings.reader.translateChapterAhead.get(),
            !pages.isEmpty
        else { return }
        aheadTask = Task {
            for (index, page) in pages.enumerated() {
                // a stopped task doesn't show its progress anymore, it may have been replaced by one for another chapter
                guard !Task.isCancelled else { return }
                progress = (index, pages.count)
                guard let image = await Self.loadImage(of: page, source: source, pageStore: pageStore) else { continue }
                guard !Task.isCancelled else { return }
                _ = await translate(image, page: page)
            }
            if !Task.isCancelled {
                progress = nil
            }
        }
    }

    func stopTranslatingAhead() {
        aheadTask?.cancel()
        aheadTask = nil
        progress = nil
    }

    /// Loads the image of a page like the reader does, so the translation fits the shown page.
    static func loadImage(of page: Page, source: AidokuRunner.Source?, pageStore: ReaderTemporaryPageStore) async -> UIImage? {
        let url: URL? = if let zipURL = page.zipURL.flatMap({ URL(string: $0) }), let path = page.imageURL {
            await pageStore.storeArchiveEntry(from: zipURL, path: path)
        } else {
            page.imageURL.flatMap { URL(string: $0) }
        }
        guard let url else { return nil }
        let request = await ReaderPageView.imageRequest(url: url, context: page.context, source: source)
        do {
            return try await ImagePipeline.shared.image(for: request)
        } catch {
            LogManager.logger.debug("Page translation: page image didn't load: \(error)")
            return nil
        }
    }

    /// The images of the pages before and after a page of the chapters in the reader.
    private func neighbors(of page: Page) async -> PageNeighbors? {
        await Self.neighbors(of: page, in: chapterPages[page.chapterId] ?? [], source: chapterSource, pageStore: chapterPageStore)
    }

    /// Keeps the pages of a chapter shown in the reader, e.g. one added before or after the current one in a continuous reader.
    func register(_ pages: [Page]) {
        for (chapter, pages) in Dictionary(grouping: pages, by: \.chapterId) {
            chapterPages[chapter] = pages
        }
    }

    private func waitForTurn() async {
        guard isTranslating else {
            isTranslating = true
            return
        }
        await withCheckedContinuation { continuation in
            waitingPages.append(continuation)
        }
    }

    private func finishTurn() {
        if let next = waitingPages.popLast() {
            next.resume()
        } else {
            isTranslating = false
        }
    }
}

// MARK: - Translating Text

@available(iOS 18.0, *)
extension PageTranslator {
    /// Translates the texts of a page with the best available model.
    func translateTexts(_ texts: [String], context: Context) async -> [String]? {
        if #available(iOS 26.0, *), let result = await translateWithLanguageModel(texts, context: context) {
            return result
        } else {
            return await translateWithSession(texts, context: context)
        }
    }

    /// Fills in bubbles the model skipped with the translation session and remembers the page as context.
    /// Returns nil if the model translated none of the bubbles.
    private func completed(_ parsed: [String?], texts: [String], output: String, context: Context) async -> [String]? {
        let missing = parsed.indices.filter { parsed[$0] == nil }
        guard missing.count < texts.count else {
            LogManager.logger.error("Page translation: unexpected language model output: \(output.prefix(200))")
            return nil
        }
        var translations = zip(parsed, texts).map { $0 ?? $1 }
        if
            !missing.isEmpty,
            let fallback = await translateWithSession(missing.map { texts[$0] }, context: context),
            fallback.count == missing.count
        {
            for (index, translation) in zip(missing, fallback) {
                translations[index] = translation
            }
        }
        recentTranslations = Array((recentTranslations + zip(texts, translations).map { (source: $0, target: $1) }).suffix(12))
        return translations
    }

    /// Translates a page's bubbles together with Apple Intelligence, which gives much more natural results
    /// than translating each bubble on its own. Bubbles the model skipped are translated with the translation session.
    /// Returns nil if the model isn't available or gave no usable output.
    @available(iOS 26.0, *)
    private func translateWithLanguageModel(_ texts: [String], context: Context) async -> [String]? {
        // comics often contain violence, so allow transforming sensitive text (only applies to plain text output)
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        guard model.isAvailable, model.supportedLanguages.contains(where: { $0.languageCode == context.target.languageCode }) else {
            if !hasLoggedModelAvailability {
                hasLoggedModelAvailability = true
                LogManager.logger.info("Page translation: Apple Intelligence unavailable (\(model.availability)), using Translate")
            }
            return nil
        }

        let prompt = PageTranslationLayout.languageModelPrompt(texts: texts, context: recentTranslations)
        let instructions = PageTranslationLayout.languageModelInstructions(source: context.sourceCode, target: context.targetCode)
        let session = LanguageModelSession(model: model) {
            instructions
        }
        let output: String
        do {
            output = try await session.respond(options: GenerationOptions(samplingMode: .greedy)) {
                prompt
            }.content
        } catch {
            LogManager.logger.error("Page translation with language model failed: \(error)")
            return nil
        }

        return await completed(PageTranslationLayout.parseNumberedLines(output, count: texts.count), texts: texts, output: output, context: context)
    }

    /// Translates texts with the translation session, which is for the languages of the chapter being read.
    private func translateWithSession(_ texts: [String], context: Context) async -> [String]? {
        guard let requests, context.source == source, context.target == target else { return nil }
        nextRequestId += 1
        let id = nextRequestId
        return await withCheckedContinuation { continuation in
            pendingRequests[id] = continuation
            if case .terminated = requests.yield(Request(id: id, texts: texts)) {
                pendingRequests.removeValue(forKey: id)?.resume(returning: nil)
            }
        }
    }
}

// MARK: - Translation Session

@available(iOS 18.0, *)
extension PageTranslator {
    /// Handles translation requests with the given session until the session's view disappears.
    func serve(_ session: TranslationSession) async {
        endSession()
        let sessionId = self.sessionId
        let availability = LanguageAvailability()
        let source = source
        let target = target

        switch await availability.status(from: source, to: target) {
            case .installed:
                break
            case .supported:
                // the first translation shows the system prompt to download the language, only ask once
                guard !hasPromptedDownload else { return }
                hasPromptedDownload = true
            default:
                return
        }
        guard sessionId == self.sessionId else { return }

        let (stream, continuation) = AsyncStream.makeStream(of: Request.self)
        requests = continuation

        for await request in stream {
            // the session must not be used after its view disappears
            guard sessionId == self.sessionId, !Task.isCancelled else { break }
            do {
                let responses = try await session.translations(from: request.texts.enumerated().map {
                    TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
                })
                var translations = request.texts
                for response in responses {
                    if let index = response.clientIdentifier.flatMap(Int.init), translations.indices.contains(index) {
                        translations[index] = response.targetText
                    }
                }
                pendingRequests.removeValue(forKey: request.id)?.resume(returning: translations)
            } catch {
                LogManager.logger.error("Page translation failed: \(error)")
                pendingRequests.removeValue(forKey: request.id)?.resume(returning: nil)
                // stop if the language download was declined or cancelled
                if await availability.status(from: source, to: target) != .installed {
                    break
                }
            }
        }

        if sessionId == self.sessionId {
            endSession()
        }
    }

    /// Stops using the current session; pending pages fall back to their originals.
    func endSession() {
        sessionId += 1
        requests?.finish()
        requests = nil
        for continuation in pendingRequests.values {
            continuation.resume(returning: nil)
        }
        pendingRequests.removeAll()
        cache.removeAllObjects()
        translatedTexts.removeAll()
        recentTranslations.removeAll()
    }
}

extension UIImage {
    // only its address is used, as the key of the associated object; it's never read or written
    nonisolated(unsafe) private static var pageTranslationOriginalKey: UInt8 = 0

    /// The original of a translated page image, attached to it for showing it again.
    var pageTranslationOriginal: UIImage? {
        get { objc_getAssociatedObject(self, &Self.pageTranslationOriginalKey) as? UIImage }
        set { objc_setAssociatedObject(self, &Self.pageTranslationOriginalKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}
