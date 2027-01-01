//
//  PageTranslator+Recognition.swift
//  Aidoku
//
//  Created by atakan72 on 12/12/26.
//

import AidokuRunner
import NaturalLanguage
import Vision

/// The images of the pages before and after a page in a continuous reader, whose lettering can be cut by the edges between them.
struct PageNeighbors {
    var previous: CGImage?
    var next: CGImage?
}

@available(iOS 18.0, *)
extension PageTranslator {
    /// The images of the pages before and after a page, or nil if the page isn't in the pages or a neighbor's image didn't load.
    static func neighbors(
        of page: Page,
        in pages: [Page],
        source: AidokuRunner.Source?,
        pageStore: ReaderTemporaryPageStore?
    ) async -> PageNeighbors? {
        guard let pageStore, let index = pages.firstIndex(of: page) else { return nil }
        /// The image of the page at an index, nil if there's no image page there, or false if its image didn't load.
        func image(at index: Int) async -> (image: CGImage?, isLoaded: Bool) {
            guard pages.indices.contains(index), pages[index].type == .imagePage, !pages[index].isTextPage else { return (nil, true) }
            let image = await loadImage(of: pages[index], source: source, pageStore: pageStore)?.cgImage
            return (image, image != nil)
        }
        let previous = await image(at: index - 1)
        let next = await image(at: index + 1)
        guard previous.isLoaded, next.isLoaded else { return nil }
        return PageNeighbors(previous: previous.image, next: next.image)
    }

    /// Recognizes the text blocks of a page. In a continuous reader, lettering can be cut by the edge between two pages,
    /// so the page is recognized together with the adjoining parts of its neighbors: blocks cut by its edges are then whole,
    /// with coordinates outside the page. Each of the two pages erases its part, and the one with the block's center translates it.
    @concurrent
    nonisolated static func recognizeBlocks(
        in pageImage: CGImage,
        neighbors: PageNeighbors = PageNeighbors(),
        language: Locale.Language,
        isRightToLeft: Bool
    ) async -> [PageTranslationLayout.Block] {
        let (cgImage, top) = stitched(pageImage, previous: neighbors.previous, next: neighbors.next)
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        if let recognitionLanguage = PageTranslationLayout.recognitionLanguage(for: language, supported: request.supportedRecognitionLanguages) {
            request.recognitionLanguages = [recognitionLanguage]
            request.usesLanguageCorrection = true
        } else {
            // Vision can't read every language (e.g. Indonesian or Turkish): it then uses the closest of its own,
            // without correcting the words into that language
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = false
        }

        /// The plausible lines of observations in a part of the image.
        func lines(_ observations: [RecognizedTextObservation], in part: CGRect) -> [(line: PageTranslationLayout.Line, confidence: Float)] {
            observations.flatMap { observation -> [(line: PageTranslationLayout.Line, confidence: Float)] in
                guard
                    let candidate = observation.topCandidates(1).first,
                    case let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines),
                    !text.isEmpty
                else { return [] }
                func imageRect(_ normalized: NormalizedRect) -> CGRect {
                    PageTranslationLayout.imageRect(fromNormalized: normalized.cgRect, imageSize: part.size)
                        .offsetBy(dx: part.minX, dy: part.minY)
                }
                let line = PageTranslationLayout.Line(text: text, rect: imageRect(observation.boundingBox))
                let wordRanges = candidate.string.split(whereSeparator: \.isWhitespace).map { $0.startIndex..<$0.endIndex }
                let words = wordRanges.compactMap { range in
                    candidate.boundingBox(for: range).map {
                        PageTranslationLayout.Line(text: String(candidate.string[range]), rect: imageRect($0.boundingBox))
                    }
                }
                var split = [line]
                if words.count == wordRanges.count, case let runs = PageTranslationLayout.splitLine(words: words), runs.count > 1 {
                    split = runs
                }
                return split.filter(PageTranslationLayout.isPlausible).map { ($0, candidate.confidence) }
            }
        }
        var recognized: [(line: PageTranslationLayout.Line, confidence: Float)] = []
        var detected: [CGRect] = []
        // webtoon strips are read in overlapping parts, see `recognitionParts`
        for part in PageTranslationLayout.recognitionParts(imageSize: imageSize) {
            guard let image = cgImage.cropping(to: part.rect) else { continue }
            var partRequest = request
            // allow small lettering on tall pages (default is 1/32 of the image height), down to about 1% of the width
            partRequest.minimumTextHeightFraction = Float(min(1 / 32, max(8, 0.011 * imageSize.width) / part.rect.height))
            let observations: [RecognizedTextObservation]
            do {
                observations = try await partRequest.perform(on: image)
            } catch {
                LogManager.logger.error("Page translation OCR failed: \(error)")
                return []
            }
            recognized += lines(observations, in: part.rect).filter { part.core.contains($0.line.rect.midY) }
            detected += ((try? await DetectTextRectanglesRequest().perform(on: image)) ?? [])
                .map {
                    PageTranslationLayout.imageRect(fromNormalized: $0.boundingBox.cgRect, imageSize: part.rect.size)
                        .offsetBy(dx: part.rect.minX, dy: part.rect.minY)
                }
                .filter { part.core.contains($0.midY) }
        }

        // stylized lettering is often only read on its own: text found where no line was read is read again, cut out
        let missed = detected.filter { rect in
            rect.height >= 0.01 * imageSize.width && !recognized.contains { $0.line.rect.intersects(rect) }
        }
        for part in PageTranslationLayout.textRegions(missed, in: CGRect(origin: .zero, size: imageSize)).prefix(6) {
            guard let image = cgImage.cropping(to: part) else { continue }
            var partRequest = request
            partRequest.minimumTextHeightFraction = 1 / 32
            guard let partObservations = try? await partRequest.perform(on: image) else { continue }
            let found = lines(partObservations, in: part).filter {
                $0.confidence >= 0.5 && $0.line.text.filter(\.isLetter).count >= 2
                    && !recognized.map(\.line.rect).contains(where: $0.line.rect.intersects)
            }
            recognized += found
        }
        let blocks = PageTranslationLayout.blocks(from: PageTranslationLayout.keptLines(recognized))
            .filter { $0.text.filter(\.isLetter).count >= 2 }
            .map { $0.offsetBy(dy: -CGFloat(top)) }
            .filter { $0.rect.maxY > 0 && $0.rect.minY < CGFloat(pageImage.height) }
        return PageTranslationLayout.readingOrder(blocks, rightToLeft: isRightToLeft)
    }

    /// Whether recognized text is clearly in the given language, like a page that doesn't need translating.
    /// Little text (e.g. a few sound effects) can't tell, and counts as not in the language.
    nonisolated static func isWritten(in language: Locale.Language, _ texts: [String]) -> Bool {
        let text = texts.joined(separator: "\n")
        guard text.filter(\.isLetter).count >= 20 else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard
            let dominant = recognizer.dominantLanguage,
            Locale.Language(identifier: dominant.rawValue).languageCode == language.languageCode
        else { return false }
        return (recognizer.languageHypotheses(withMaximum: 1)[dominant] ?? 0) >= 0.7
    }

    /// The image with up to half its width of the images above and below it, scaled to its width like in the reader,
    /// and the height of the part above.
    private nonisolated static func stitched(_ image: CGImage, previous: CGImage?, next: CGImage?) -> (image: CGImage, top: Int) {
        let width = image.width
        func scaledHeight(_ neighbor: CGImage) -> Int {
            Int((Double(neighbor.height) * Double(width) / Double(neighbor.width)).rounded())
        }
        let top = previous.map { min(scaledHeight($0), width / 2) } ?? 0
        let bottom = next.map { min(scaledHeight($0), width / 2) } ?? 0
        guard
            top + bottom > 0,
            let context = CGContext(
                data: nil,
                width: width,
                height: top + image.height + bottom,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else { return (image, 0) }
        // drawn from the bottom up: the top of the next image, the image, and the bottom of the previous one
        if let next {
            context.draw(next, in: CGRect(x: 0, y: bottom - scaledHeight(next), width: width, height: scaledHeight(next)))
        }
        context.draw(image, in: CGRect(x: 0, y: bottom, width: width, height: image.height))
        if let previous {
            context.draw(previous, in: CGRect(x: 0, y: bottom + image.height, width: width, height: scaledHeight(previous)))
        }
        return context.makeImage().map { ($0, top) } ?? (image, 0)
    }
}
