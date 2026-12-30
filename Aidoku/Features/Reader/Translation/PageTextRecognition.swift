import UIKit
import Vision

/// Text boxes use normalized, top-left coordinates in the displayed image.
struct PageTextBlock: Equatable {
    let text: String
    let rect: CGRect
}

enum PageTextRecognition {
    static func recognize(_ image: UIImage, source: String) async throws -> [PageTextBlock] {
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
        var lines: [PageTextBlock] = []
        // Keep small lettering readable even on very long webtoon strips.
        let step = max(1400, min(3200, bitmap.width * 2))
        for start in stride(from: 0, to: bitmap.height, by: step) {
            try Task.checkCancellation()
            let end = min(start + step, bitmap.height)
            let top = max(0, start - step / 5)
            let bottom = min(bitmap.height, end + step / 5)
            let tile = CGRect(x: 0, y: CGFloat(top), width: width, height: CGFloat(bottom - top))
            guard let crop = bitmap.cropping(to: tile) else { throw PageTranslationError.image }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.minimumTextHeight = 0.006
            if source.isEmpty {
                if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
            } else {
                let languages = try request.supportedRecognitionLanguages()
                guard let language = languages.first(where: { $0 == source || $0.hasPrefix(source + "-") }) else {
                    throw PageTranslationError.language
                }
                request.recognitionLanguages = [language]
            }
            try VNImageRequestHandler(cgImage: crop).perform([request])
            for observation in request.results ?? [] {
                guard let candidate = observation.topCandidates(1).first else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let box = observation.boundingBox
                let rect = CGRect(x: box.minX * width, y: tile.minY + (1 - box.maxY) * tile.height,
                                  width: box.width * width, height: box.height * tile.height)
                guard rect.midY >= CGFloat(start), rect.midY < CGFloat(end), rect.width > 0, rect.height > 0 else { continue }
                lines.append(.init(text: text, rect: rect))
            }
        }
        try Task.checkCancellation()
        let blocks = group(lines)
        guard !blocks.isEmpty else { throw PageTranslationError.empty }
        return blocks.map { .init(text: $0.text, rect: $0.rect.applying(.init(scaleX: 1 / width, y: 1 / height))) }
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
