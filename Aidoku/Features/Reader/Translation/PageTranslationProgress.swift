import SwiftUI
import Translation

struct PageTranslationProgress: View {
    let image: UIImage
    let config: PageTranslationConfig
    let options: URLSessionConfiguration
    let timing: PageTranslationTiming
    let prepared: PagePreparation.Work?
    let preview: @MainActor @Sendable ([PageTextBlock], Int, String) -> Void
    let canSend: @MainActor () -> Bool
    let finish: @MainActor (Result<([PageTextBlock], [String]), Error>) -> Void
    @State private var blocks: [PageTextBlock] = []

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(NSLocalizedString(blocks.isEmpty ? "PAGE_TRANSLATION_READING" : "PAGE_TRANSLATION_RUNNING"))
                .font(.subheadline.weight(.medium))
            Button {
                finish(.failure(CancellationError()))
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .font(.title3)
            }
            .accessibilityLabel(NSLocalizedString("CANCEL"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: Capsule())
        .task {
            do {
                try config.validate()
                let recognized: [PageTextBlock]
                if let prepared {
                    recognized = try await prepared.value
                } else {
                    try Task.checkCancellation()
                    recognized = try await PageTextRecognition.recognize(image, source: config.source, diskCache: config.caches)
                }
                try Task.checkCancellation()
                timing.recognized()
                let texts = recognized.map(\.text)
                let cached = await TranslationCache.shared.lookup(texts, config: config)
                try Task.checkCancellation()
                guard canSend() else { throw CancellationError() }
                if let cached {
                    finish(.success((recognized, cached)))
                    return
                }
                timing.translating()
                blocks = recognized
                if config.provider != .device {
                    let translations = try await PageTranslationService.translate(
                        texts, config: config, options: options
                    ) { index, text in
                        preview(recognized, index, text)
                    }
                    try Task.checkCancellation()
                    timing.translated()
                    await TranslationCache.shared.store(translations, texts: texts, config: config)
                    finish(.success((recognized, translations)))
                }
            } catch {
                finish(.failure(error))
            }
        }
        .background {
            if #available(iOS 18.0, *), config.provider == .device, !blocks.isEmpty {
                deviceTask
            }
        }
    }

    @available(iOS 18.0, *)
    private var deviceTask: some View {
        let source = config.source.isEmpty ? nil : Locale.Language(identifier: config.source)
        let target = Locale.Language(identifier: config.target)
        return Color.clear.translationTask(source: source, target: target) { session in
            do {
                let requests = blocks.enumerated().map {
                    TranslationSession.Request(sourceText: $0.element.text, clientIdentifier: String($0.offset))
                }
                let responses = try await session.translations(from: requests)
                try Task.checkCancellation()
                let translations = try requests.map { request in
                    guard let result = responses.first(where: { $0.clientIdentifier == request.clientIdentifier }),
                          !result.targetText.isEmpty else { throw PageTranslationError.response }
                    return result.targetText
                }
                timing.translated()
                await TranslationCache.shared.store(translations, texts: blocks.map(\.text), config: config)
                finish(.success((blocks, translations)))
            } catch {
                finish(.failure(error is CancellationError ? error : PageTranslationError.local))
            }
        }
    }
}
