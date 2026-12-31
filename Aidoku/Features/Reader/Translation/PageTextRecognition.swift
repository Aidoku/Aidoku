import UIKit
import Vision

/// Text boxes use normalized, top-left coordinates in the displayed image.
struct PageTextBlock: Equatable, Codable {
    let text: String
    let rect: CGRect
    enum Style: String, Codable { case dialogue, heading, paragraph, reading }
    var interior: CGRect?
    var style: Style = .dialogue
    var alternatives: [CGRect] = []
}

enum PageTextRecognition {
    private static let cache = PageRecognitionCache()

    static func recognize(_ image: UIImage, source: String, diskCache: Bool = false) async throws -> [PageTextBlock] {
        try Task.checkCancellation()
        if let hit = await cache.blocks(image, source: source) { return hit }
        let result = try await PageRecognitionStore.shared.recognize(image, source: source, diskCache: diskCache) {
            if let hit = await cache.blocks(image, source: source) { return hit }
            return try await analyze(image, source: source)
        }
        try Task.checkCancellation()
        await cache.store(result, image: image, source: source)
        return result
    }

    private static func analyze(_ image: UIImage, source: String) async throws -> [PageTextBlock] {
        let bitmap: CGImage?
        if image.imageOrientation == .up {
            bitmap = image.cgImage
        } else {
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            bitmap = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
                image.draw(at: .zero)
            }.cgImage
        }
        guard let bitmap else { throw PageTranslationError.image }
        let width = CGFloat(bitmap.width)
        let height = CGFloat(bitmap.height)
        var blocks: [PageTextBlock] = []
        // Keep small lettering readable even on very long webtoon strips.
        let step = max(1400, min(3200, bitmap.width * 2))
        for start in stride(from: 0, to: bitmap.height, by: step) {
            try Task.checkCancellation()
            let end = min(start + step, bitmap.height)
            let top = max(0, start - step / 5)
            let bottom = min(bitmap.height, end + step / 5)
            let full = top == 0 && bottom == bitmap.height
            let tile = CGRect(x: 0, y: CGFloat(top), width: width, height: CGFloat(bottom - top))
            guard let crop = full ? bitmap : bitmap.cropping(to: tile) else { throw PageTranslationError.image }
            let original = full && image.imageOrientation == .up ? image : nil
            let grouped = try await recognizeTile(crop, source: source, original: original)
            for block in grouped {
                let rect = block.rect.offsetBy(dx: 0, dy: tile.minY)
                guard rect.midY >= CGFloat(start), rect.midY < CGFloat(end) else { continue }
                let interior = block.interior?.offsetBy(dx: 0, dy: tile.minY)
                let alternatives = block.alternatives.map { $0.offsetBy(dx: 0, dy: tile.minY) }
                blocks.append(.init(text: block.text, rect: rect, interior: interior, style: block.style, alternatives: alternatives))
            }
        }
        guard !blocks.isEmpty else { throw PageTranslationError.empty }
        let scale = CGAffineTransform(scaleX: 1 / width, y: 1 / height)
        return blocks.map { block in
            .init(text: block.text, rect: block.rect.applying(scale), interior: block.interior?.applying(scale),
                  style: block.style, alternatives: block.alternatives.map { $0.applying(scale) })
        }
    }

    static func read(_ bitmap: CGImage, source: String, original: UIImage? = nil) async throws -> [PageTextBlock] {
        let width = CGFloat(bitmap.width), height = CGFloat(bitmap.height)
        func line(_ string: String?, _ box: CGRect) -> PageTextBlock? {
            guard let text = string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, !box.isEmpty else { return nil }
            let rect = CGRect(x: box.minX * width, y: (1 - box.maxY) * height, width: box.width * width, height: box.height * height)
            return .init(text: text, rect: rect)
        }

        if #available(iOS 18.0, *) {
            let language = source.isEmpty ? nil : source
            if let language {
                let supported = RecognizeTextRequest().supportedRecognitionLanguages
                guard supported.contains(where: { $0.languageCode == Locale.Language(identifier: language).languageCode }) else {
                    throw PageTranslationError.language
                }
            }
            let observations: [RecognizedTextObservation]
            if let original {
                observations = try await ReaderTextAnalysis.shared.observations(for: original, bitmap: bitmap, language: language)
            } else {
                observations = try await ReaderTextAnalysis.read(bitmap, language: language)
            }
            return observations.compactMap { line($0.topCandidates(1).first?.string, $0.boundingBox.cgRect) }
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if source.isEmpty {
            if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
        } else {
            let languages = try request.supportedRecognitionLanguages()
            guard let language = languages.first(where: { $0 == source || $0.hasPrefix(source + "-") }) else {
                throw PageTranslationError.language
            }
            request.recognitionLanguages = [language]
        }
        try VNImageRequestHandler(cgImage: bitmap).perform([request])
        return (request.results ?? []).compactMap { line($0.topCandidates(1).first?.string, $0.boundingBox) }
    }

    // Compare line spacing in pixels, not normalized units. A narrow gutter between
    // adjacent bubbles must not become a word space on a wide spread.
    static func group(_ lines: [PageTextBlock]) -> [PageTextBlock] {
        var remaining = lines
        var blocks: [PageTextBlock] = []
        while let seed = remaining.popLast() {
            var cluster = [seed]
            var cursor = 0
            while cursor < cluster.count {
                let line = cluster[cursor]
                for index in remaining.indices.reversed() where neighbors(line.rect, remaining[index].rect) {
                    cluster.append(remaining.remove(at: index))
                }
                cursor += 1
            }
            let vertical = seed.rect.height > seed.rect.width
            cluster.sort { vertical ? $0.rect.midX > $1.rect.midX : $0.rect.midY < $1.rect.midY }
            let text = cluster.map(\.text).joined(separator: vertical ? "" : " ")
            let rect = cluster.reduce(CGRect.null) { $0.union($1.rect) }
            blocks.append(.init(text: text, rect: rect))
        }
        return blocks.sorted {
            if $0.rect.minY == $1.rect.minY { return $0.rect.minX < $1.rect.minX }
            return $0.rect.minY < $1.rect.minY
        }
    }

    private static func neighbors(_ a: CGRect, _ b: CGRect) -> Bool {
        let vertical = a.height > a.width
        guard vertical == (b.height > b.width) else { return false }
        let thickness = min(vertical ? a.width : a.height, vertical ? b.width : b.height)
        let largest = max(vertical ? a.width : a.height, vertical ? b.width : b.height)
        let overlapX = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let overlapY = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        let overlap = vertical ? overlapY : overlapX
        let span = vertical ? min(a.height, b.height) : min(a.width, b.width)
        let spacing = vertical ? -overlapX : -overlapY
        return largest < 2 * thickness && overlap > span * 0.45 && spacing < thickness * 0.85
    }
}

private actor PageRecognitionCache {
    private struct Entry {
        weak var image: UIImage?
        let source: String
        let blocks: [PageTextBlock]
    }

    private var entries: [Entry] = []

    func blocks(_ image: UIImage, source: String) -> [PageTextBlock]? {
        entries.removeAll { $0.image == nil }
        return entries.first { $0.image === image && $0.source == source }?.blocks
    }

    func store(_ blocks: [PageTextBlock], image: UIImage, source: String) {
        if entries.count >= 6 { entries.removeFirst() }
        entries.append(Entry(image: image, source: source, blocks: blocks))
    }
}
