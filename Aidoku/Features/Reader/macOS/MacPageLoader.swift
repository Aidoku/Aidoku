//
//  MacPageLoader.swift
//  Aidoku (macOS)
//
//  Resolves reader Page models to images/text for the macOS reader. Mirrors
//  ReaderPageView.setPage (iOS): embedded images, archive entries, URLs (with the
//  source's request modifiers + page processors) and base64 data.
//

#if os(macOS)
import AidokuRunner
import AppKit
import Nuke

enum MacPageContent {
    case image(NSImage)
    case text(String)
}

@MainActor
final class MacPageLoader {
    private let source: AidokuRunner.Source?
    private let temporaryPageStore: ReaderTemporaryPageStore
    private var cache: [String: MacPageContent] = [:]
    private var inFlight: [String: Task<MacPageContent?, Never>] = [:]

    init(source: AidokuRunner.Source?, temporaryPageStore: ReaderTemporaryPageStore) {
        self.source = source
        self.temporaryPageStore = temporaryPageStore
    }

    func reset() {
        inFlight.values.forEach { $0.cancel() }
        inFlight = [:]
        cache = [:]
    }

    func cached(_ page: Page) -> MacPageContent? {
        cache[page.key]
    }

    func invalidate(_ page: Page) {
        cache[page.key] = nil
        inFlight[page.key]?.cancel()
        inFlight[page.key] = nil
    }

    /// Loads (or joins an in-flight load of) a page's content.
    func load(_ page: Page) async -> MacPageContent? {
        if let cached = cache[page.key] {
            return cached
        }
        if let task = inFlight[page.key] {
            return await task.value
        }
        let task = Task { await self.resolve(page) }
        inFlight[page.key] = task
        let result = await task.value
        inFlight[page.key] = nil
        if let result {
            cache[page.key] = result
            trimCache(keeping: page)
        }
        return result
    }

    /// Fire-and-forget loads for upcoming pages.
    func prefetch(_ pages: some Sequence<Page>) {
        for page in pages where cache[page.key] == nil && inFlight[page.key] == nil {
            Task { _ = await load(page) }
        }
    }

    private func trimCache(keeping page: Page) {
        // keep memory bounded: drop pages far from the one just loaded
        let limit = 24
        guard cache.count > limit else { return }
        let farthest = cache.keys
            .compactMap { key -> (String, Int)? in
                guard let index = Int(key.split(separator: "|").last ?? "") else { return nil }
                return (key, abs(index - page.index))
            }
            .sorted { $0.1 > $1.1 }
            .prefix(cache.count - limit)
        for (key, _) in farthest {
            cache[key] = nil
        }
    }

    // MARK: Resolution

    private func resolve(_ page: Page) async -> MacPageContent? {
        if let image = page.image {
            return .image(Self.applyLocalProcessors(image))
        } else if let zipURL = page.zipURL, let url = URL(string: zipURL), let filePath = page.imageURL {
            guard let extracted = await temporaryPageStore.storeArchiveEntry(from: url, path: filePath) else {
                return nil
            }
            if filePath.lowercased().hasSuffix(".txt") {
                guard
                    let data = try? Data(contentsOf: extracted),
                    let text = String(data: data, encoding: .utf8)
                else { return nil }
                return .text(text)
            }
            return await loadImage(url: extracted, context: nil)
        } else if let urlString = page.imageURL, let url = URL(string: urlString) {
            return await loadImage(url: url, context: page.context)
        } else if let base64 = page.base64 {
            let image = await Task.detached { () -> NSImage? in
                guard let data = Data(base64Encoded: base64) else { return nil }
                return NSImage(data: data)
            }.value
            return image.map { .image(Self.applyLocalProcessors($0)) }
        } else if let text = page.text {
            return .text(text)
        }
        return nil
    }

    private func loadImage(url: URL, context: PageContext?) async -> MacPageContent? {
        let request = await Self.imageRequest(url: url, context: context, source: source)
        do {
            let response = try await ImagePipeline.shared.imageTask(with: request).response
            return .image(response.image)
        } catch {
            // sources that process pages may still produce an image without the network data
            guard
                request.userInfo[.processesKey] as? Bool == true,
                let processor = request.processors.first(where: { $0 is PageInterceptorProcessor }) as? PageInterceptorProcessor
            else { return nil }
            switch error {
                case .dataLoadingFailed, .dataIsEmpty, .decodingFailed:
                    let result = await Task.detached { try? processor.processWithoutImage(request: request) }.value
                    return result.map { .image($0.image) }
                default:
                    return nil
            }
        }
    }

    /// Same request + processor configuration as ReaderPageView.imageRequest (iOS).
    static func imageRequest(url: URL, context: PageContext?, source: AidokuRunner.Source?) async -> ImageRequest {
        let urlRequest = if !url.isFileURL, let source {
            await source.getModifiedImageRequest(url: url, context: context)
        } else {
            URLRequest(url: url)
        }
        var processors: [ImageProcessing] = []
        var usePageProcessor = false
        if let source, source.features.processesPages, !url.isFileURL {
            processors.append(PageInterceptorProcessor(source: source, pageContext: context))
            usePageProcessor = true
        }
        if UserDefaults.standard.bool(forKey: "Reader.cropBorders") {
            processors.append(CropBordersProcessor())
        }
        if UserDefaults.standard.bool(forKey: "Reader.downsampleImages") {
            processors.append(DownsampleProcessor(width: Self.downsampleWidth))
        } else if UserDefaults.standard.bool(forKey: "Reader.upscaleImages") {
            processors.append(UpscaleProcessor())
        }
        return ImageRequest(urlRequest: urlRequest, processors: processors, userInfo: [.processesKey: usePageProcessor])
    }

    private static func applyLocalProcessors(_ image: NSImage) -> NSImage {
        var image = image
        if UserDefaults.standard.bool(forKey: "Reader.cropBorders") {
            image = CropBordersProcessor().process(image) ?? image
        }
        if UserDefaults.standard.bool(forKey: "Reader.downsampleImages") {
            image = DownsampleProcessor(width: downsampleWidth).process(image) ?? image
        } else if UserDefaults.standard.bool(forKey: "Reader.upscaleImages") {
            image = UpscaleProcessor().process(image) ?? image
        }
        return image
    }

    /// Windows resize freely on macOS, so downsample to the screen width rather than the window.
    private static var downsampleWidth: CGFloat {
        NSScreen.main?.frame.width ?? 1440
    }
}
#endif
