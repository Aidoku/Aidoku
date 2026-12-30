import UIKit

extension PageTextRecognition {
    private struct Bubble {
        let region: PageBubbleRegions.Region
        var lines: [PageTextBlock] = []

        var vertical: Bool {
            let ink = region.ink
            return ink.height > ink.width * 1.4 && (lines.isEmpty || lines.contains { $0.rect.height > $0.rect.width })
        }

        var needsRetry: Bool {
            guard !lines.isEmpty else { return true }
            let found = lines.reduce(CGRect.null) { $0.union($1.rect) }
            let ink = region.ink
            let coverage = ink.intersection(found)
            if coverage.height < ink.height * 0.82 || coverage.width < ink.width * 0.76 { return true }
            return vertical && lines.contains { line in
                let letters = line.text.filter { $0.isLetter }
                return !letters.isEmpty && letters.contains { $0.isASCII } && letters.contains { !$0.isASCII }
            }
        }

        var hasDialogue: Bool {
            lines.contains { line in line.text.filter { $0.isLetter && !$0.isASCII }.count >= 2 }
        }

        func block() -> PageTextBlock? {
            guard !lines.isEmpty else { return nil }
            let ordered: [PageTextBlock]
            if vertical {
                // A column can be split at a pause. Read its fragments from the top before moving left.
                var columns: [[PageTextBlock]] = []
                for line in lines.sorted(by: { $0.rect.midX > $1.rect.midX }) {
                    if let column = columns.last?.first, column.rect.midX - line.rect.midX < column.rect.width * 0.55 {
                        columns[columns.count - 1].append(line)
                    } else {
                        columns.append([line])
                    }
                }
                ordered = columns.flatMap { $0.sorted { $0.rect.minY < $1.rect.minY } }.filter { line in
                    // Isolated vertical punctuation is often recognized as a mixture of
                    // dots and digits. Keep standalone numbers, including dates and prices.
                    let symbols = line.text.filter { $0.isPunctuation || $0.isSymbol }
                    return !hasDialogue || line.text.contains(where: \.isLetter) || symbols.count < 3
                        || symbols.count * 2 <= line.text.count
                }
            } else {
                ordered = lines.sorted { $0.rect.midY < $1.rect.midY }
            }
            let text = ordered.map(\.text).joined(separator: vertical ? "" : " ")
            guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
            return .init(text: text, rect: region.ink)
        }
    }

    static func recognizeTile(_ bitmap: CGImage, source: String, original: UIImage?) async throws -> [PageTextBlock] {
        let backgrounds = PageBubbleRegions.detect(in: bitmap, includingSparse: true)
        let regions = backgrounds.filter { !$0.sparse }
        try Task.checkCancellation()
        var firstPass: [Int: [PageTextBlock]]?
        if #available(iOS 18.0, *), let original,
           ["", "ja", "zh-Hans", "zh-Hant"].contains(source), (4...16).contains(regions.count),
           regions.allSatisfy({ $0.ink.height > $0.ink.width * 1.6 }),
           !(await ReaderTextAnalysis.shared.hasAnalysis(for: original, language: source.isEmpty ? nil : source)) {
            // Only skip the full scan when every detected region yielded vertical dialogue.
            let empty = regions.map { Bubble(region: $0) }
            let packed = try await readRegions(Array(empty.indices), bubbles: empty, bitmap: bitmap, source: source)
            let result = empty.indices.compactMap { index -> PageTextBlock? in
                guard let candidates = packed[index] else { return nil }
                let bubble = Bubble(region: regions[index], lines: candidates)
                guard bubble.vertical, bubble.hasDialogue, !bubble.needsRetry else { return nil }
                return bubble.block()
            }
            if result.count == regions.count { return layout(orderedBlocks(result), in: backgrounds) }
            firstPass = packed
        }
        try Task.checkCancellation()
        let lines = try await read(bitmap, source: source, original: original)
        try Task.checkCancellation()
        if let paragraphs = document(lines, width: CGFloat(bitmap.width)) { return paragraphs }
        let blocks = try await groupBubbles(lines, regions: regions, in: bitmap, source: source, firstPass: firstPass)
        return layout(blocks, in: backgrounds)
    }

    // Keep OCR geometry for ordering and masking. Only expand a single, isolated dialogue.
    static func layout(_ blocks: [PageTextBlock], in regions: [PageBubbleRegions.Region]) -> [PageTextBlock] {
        var result = blocks
        for region in regions where region.interior != region.ink || !region.alternatives.isEmpty {
            let area = region.interior
            let occupied = region.alternatives.reduce(area.union(region.ink)) { $0.union($1) }
            let matches = blocks.indices.filter { occupied.intersects(blocks[$0].rect) }
            guard matches.count == 1, let index = matches.first,
                  occupied.insetBy(dx: -1, dy: -1).contains(blocks[index].rect), region.ink.intersects(blocks[index].rect),
                  !result.contains(where: { item in
                      item.interior?.intersects(occupied) == true || item.alternatives.contains(where: occupied.intersects)
                  }) else { continue }
            if area != region.ink { result[index].interior = area }
            result[index].alternatives = region.alternatives
        }
        return result
    }

    static func groupBubbles(
        _ lines: [PageTextBlock], regions: [PageBubbleRegions.Region], in bitmap: CGImage, source: String,
        firstPass: [Int: [PageTextBlock]]? = nil
    ) async throws -> [PageTextBlock] {
        guard !regions.isEmpty else { return group(lines) }
        var bubbles = regions.map { Bubble(region: $0) }
        var outside = [PageTextBlock]()
        for line in lines {
            let point = CGPoint(x: line.rect.midX, y: line.rect.midY)
            if let index = regions.firstIndex(where: { $0.ink.insetBy(dx: -3, dy: -3).contains(point) }) {
                bubbles[index].lines.append(line)
            } else {
                outside.append(line)
            }
        }
        let pending = bubbles.indices.filter { bubbles[$0].needsRetry }
        if !pending.isEmpty {
            let improved: [Int: [PageTextBlock]]
            if let firstPass {
                improved = firstPass
            } else {
                improved = try await readRegions(pending, bubbles: bubbles, bitmap: bitmap, source: source)
            }
            for index in pending {
                guard let candidates = improved[index] else { continue }
                let old = bubbles[index].lines
                if candidates.contains(where: { $0.text.contains(where: \.isLetter) }) &&
                    candidates.map(\.text).joined().count >= old.map(\.text).joined().count {
                    bubbles[index].lines = candidates
                }
            }
        }
        let vertical = bubbles.filter { $0.vertical && !$0.lines.isEmpty }
        if vertical.count >= 3 {
            // Large, sparse effects outside balloons can bridge two unrelated dialogue groups.
            let typical = vertical.map { $0.region.ink.width }.sorted()[vertical.count / 2]
            outside.removeAll { line in
                let count = line.text.filter { $0.isLetter || $0.isNumber }.count
                return count == 0 || (count <= 4 && line.rect.width > typical * 1.5)
                    || (count <= 2 && line.rect.height < line.rect.width * 1.8)
            }
        }
        return orderedBlocks(bubbles.compactMap { $0.block() } + group(outside))
    }

    private static func orderedBlocks(_ blocks: [PageTextBlock]) -> [PageTextBlock] {
        blocks.sorted { $0.rect.minY == $1.rect.minY ? $0.rect.minX < $1.rect.minX : $0.rect.minY < $1.rect.minY }
    }

    private struct Slot {
        let index: Int
        let crop: CGRect
        let x: CGFloat
    }

    // Batch missed or clipped text into one bounded, white-padded strip, never one Vision request per bubble.
    private static func readRegions(
        _ indices: [Int], bubbles: [Bubble], bitmap: CGImage, source: String
    ) async throws -> [Int: [PageTextBlock]] {
        let page = CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
        var slots: [Slot] = []
        var width: CGFloat = 0, height: CGFloat = 0
        for index in indices.prefix(16) {
            let crop = bubbles[index].region.ink.integral.insetBy(dx: -2, dy: -2).intersection(page)
            guard !crop.isEmpty, crop.height < 800, width + crop.width < 1500 else { continue }
            slots.append(Slot(index: index, crop: crop, x: width + 18))
            width += crop.width + 36
            height = max(height, crop.height + 36)
        }
        guard !slots.isEmpty else { return [:] }
        let scale = min(2, 1800 / width, 1100 / height)
        let w = Int(ceil(width * scale)), h = Int(ceil(height * scale))
        guard let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return [:] }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: w, height: h))
        canvas.interpolationQuality = .high
        for slot in slots {
            guard let crop = bitmap.cropping(to: slot.crop) else { continue }
            let size = slot.crop.size.applying(.init(scaleX: scale, y: scale))
            let y = (CGFloat(h) - size.height) / 2
            canvas.draw(crop, in: CGRect(origin: CGPoint(x: slot.x * scale, y: y), size: size))
        }
        try Task.checkCancellation()
        guard let packed = canvas.makeImage() else { return [:] }
        let observations: [PageTextBlock]
        do {
            observations = try await read(packed, source: source)
        } catch {
            try Task.checkCancellation()
            return [:]
        }
        var result: [Int: [PageTextBlock]] = [:]
        for line in observations {
            let x = line.rect.midX / scale
            guard let slot = slots.first(where: { x >= $0.x && x < $0.x + $0.crop.width }) else { continue }
            let y = (CGFloat(h) / scale - slot.crop.height) / 2
            let mapped = line.rect.applying(.init(scaleX: 1 / scale, y: 1 / scale))
                .offsetBy(dx: slot.crop.minX - slot.x, dy: slot.crop.minY - y)
            result[slot.index, default: []].append(.init(text: line.text, rect: mapped))
        }
        return result
    }
}
