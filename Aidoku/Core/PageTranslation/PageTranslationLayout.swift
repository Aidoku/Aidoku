//
//  PageTranslationLayout.swift
//  Aidoku
//
//  Created by atakan72 on 12/10/26.
//

import CoreGraphics
import Foundation

/// Helpers for page translation that don't need UIKit, so they can be unit tested.
enum PageTranslationLayout {
    /// A line of recognized text, in image pixel coordinates (top left origin).
    struct Line: Equatable {
        var text: String
        var rect: CGRect
    }

    /// A group of lines that belong together, roughly one speech bubble.
    struct Block: Equatable {
        var text: String
        var lines: [Line]
        var rect: CGRect
        var lineHeight: CGFloat
        var isAllCaps: Bool

        /// The text to translate, in sentence case if it's lettered in all caps.
        var sourceText: String {
            isAllCaps ? sentenceCase(text) : text
        }

        /// The block moved vertically, e.g. from an image stitched with its neighbors to the page.
        func offsetBy(dy: CGFloat) -> Block {
            var block = self
            block.lines = lines.map { Line(text: $0.text, rect: $0.rect.offsetBy(dx: 0, dy: dy)) }
            block.rect = rect.offsetBy(dx: 0, dy: dy)
            return block
        }
    }

    /// Converts a Vision normalized rect (bottom left origin) to image pixel coordinates (top left origin).
    static func imageRect(fromNormalized rect: CGRect, imageSize: CGSize) -> CGRect {
        CGRect(
            x: rect.minX * imageSize.width,
            y: (1 - rect.maxY) * imageSize.height,
            width: rect.width * imageSize.width,
            height: rect.height * imageSize.height
        )
    }

    /// Padding around a block's text that gets erased, relative to its line height.
    static let erasePadding: CGFloat = 0.4

    /// Merges lines that are vertically adjacent and horizontally overlapping into blocks.
    static func blocks(from lines: [Line]) -> [Block] {
        var groups: [[Line]] = []
        for line in lines.sorted(by: { $0.rect.minY < $1.rect.minY }) {
            if let index = groups.lastIndex(where: { belongTogether($0[$0.count - 1], line) }) {
                groups[index].append(line)
            } else {
                groups.append([line])
            }
        }

        // merge groups whose erased areas overlap, so translations are never drawn on top of each other,
        // padded as much as the smaller lettering, so a large sound effect next to a bubble stays apart from it
        func overlap(_ first: [Line], _ second: [Line]) -> Bool {
            let padding = (first + second).map(\.rect.height).min().map { $0 * erasePadding } ?? 0
            func area(_ group: [Line]) -> CGRect {
                group.dropFirst().reduce(group[0].rect) { $0.union($1.rect) }.insetBy(dx: -padding, dy: -padding)
            }
            return area(first).intersects(area(second))
        }
        var index = 0
        while index < groups.count {
            if let other = groups.indices.first(where: { $0 != index && overlap(groups[$0], groups[index]) }) {
                groups[min(index, other)] += groups[max(index, other)]
                groups.remove(at: max(index, other))
                index = 0
            } else {
                index += 1
            }
        }

        return groups.map { group in
            let group = group.sorted(by: isBefore)
            let text = joinLines(group.map(\.text))
            let heights = group.map(\.rect.height).sorted()
            return Block(
                text: text,
                lines: group,
                rect: group.dropFirst().reduce(group[0].rect) { $0.union($1.rect) },
                lineHeight: heights[heights.count / 2],
                isAllCaps: isAllCaps(text)
            )
        }
    }

    static func belongTogether(_ upper: Line, _ lower: Line) -> Bool {
        let height = min(upper.rect.height, lower.rect.height)
        guard height > 0, max(upper.rect.height, lower.rect.height) <= height * 2 else { return false }
        let gap = lower.rect.minY - upper.rect.maxY
        let overlap = min(upper.rect.maxX, lower.rect.maxX) - max(upper.rect.minX, lower.rect.minX)
        return gap <= height && gap >= -height * 0.5 && overlap > 0
    }

    /// Reading order: left to right within a row, otherwise top to bottom.
    static func isBefore(_ first: Line, _ second: Line) -> Bool {
        let verticalOverlap = min(first.rect.maxY, second.rect.maxY) - max(first.rect.minY, second.rect.minY)
        if verticalOverlap > min(first.rect.height, second.rect.height) / 2 {
            return first.rect.minX < second.rect.minX
        }
        return first.rect.minY < second.rect.minY
    }

    /// Sorts blocks in reading order: from top to bottom, and blocks side by side from left to right,
    /// or from right to left for manga.
    static func readingOrder(_ blocks: [Block], rightToLeft: Bool) -> [Block] {
        blocks.sorted { first, second in
            let overlap = min(first.rect.maxY, second.rect.maxY) - max(first.rect.minY, second.rect.minY)
            if overlap > min(first.rect.height, second.rect.height) / 2 {
                return rightToLeft ? first.rect.maxX > second.rect.maxX : first.rect.minX < second.rect.minX
            }
            return first.rect.minY < second.rect.minY
        }
    }

    /// Joins lines with spaces, merging words hyphenated across a line break.
    static func joinLines(_ lines: [String]) -> String {
        var result = ""
        for line in lines {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if
                result.hasSuffix("-"),
                result.dropLast().last?.isLetter == true,
                line.first?.isLetter == true
            {
                result.removeLast()
                result += line
            } else {
                result += result.isEmpty ? line : " " + line
            }
        }
        return result
    }

    static func isAllCaps(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter)
        guard letters.count >= 2 else { return false }
        return Double(letters.filter(\.isUppercase).count) / Double(letters.count) >= 0.8
    }

    /// Converts ALL CAPS comic text to sentence case, which translates much better.
    static func sentenceCase(_ text: String) -> String {
        var words: [String] = []
        var capitalizeNext = true
        for word in text.lowercased().split(separator: " ") {
            var word = String(word)
            if word == "i" || word.hasPrefix("i'") || word.hasPrefix("i’") {
                word = "I" + word.dropFirst()
            }
            if let index = word.firstIndex(where: \.isLetter) {
                if capitalizeNext {
                    word.replaceSubrange(index...index, with: word[index].uppercased())
                }
                capitalizeNext = false
            }
            if let last = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’)")).last, ".!?…".contains(last) {
                capitalizeNext = true
            }
            words.append(word)
        }
        return words.joined(separator: " ")
    }

    /// Median of the given channel values.
    static func median(_ values: [UInt8]) -> UInt8 {
        guard !values.isEmpty else { return 255 }
        return values.sorted()[values.count / 2]
    }

    /// Whether dark text is more readable than light text on the given color (components 0...1).
    static func prefersDarkText(red: CGFloat, green: CGFloat, blue: CGFloat) -> Bool {
        0.299 * red + 0.587 * green + 0.114 * blue > 0.5
    }

    /// The smallest font size (in pixels) that's still readable when the page is shown at screen width.
    static func minimumFontSize(imageWidth: CGFloat) -> CGFloat {
        max(8, imageWidth * 0.022)
    }

    /// Shrinks the font size from `maximum` until the text fits into `size`, but never below `minimum`.
    /// `measure` returns the wrapped text height and the width of the widest word for a font size.
    static func fittingFontSize(
        maximum: CGFloat,
        minimum: CGFloat,
        size: CGSize,
        measure: (CGFloat) -> (height: CGFloat, widestWord: CGFloat)
    ) -> CGFloat {
        let minimum = min(minimum, maximum)
        var fontSize = maximum
        while fontSize > minimum {
            let measured = measure(fontSize)
            if measured.height <= size.height && measured.widestWord <= size.width {
                return fontSize
            }
            fontSize = max(minimum, fontSize * 0.9)
        }
        return minimum
    }

    /// The smallest width between `minimum` and `maximum` at which the text keeps the height it has at `maximum`,
    /// so its lines are about equally long instead of one full line and a few words.
    static func balancedWidth(minimum: CGFloat, maximum: CGFloat, height: (CGFloat) -> CGFloat) -> CGFloat {
        let targetHeight = height(maximum)
        var low = min(minimum, maximum)
        var high = maximum
        while high - low > 1 {
            let mid = (low + high) / 2
            if height(mid) <= targetHeight {
                high = mid
            } else {
                low = mid
            }
        }
        return high
    }

    // MARK: - Language Model

    /// The English name of a language code, for prompts.
    static func languageName(_ code: String) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }

    /// Instructions for translating comic pages from the `source` to the `target` language (language codes).
    static func languageModelInstructions(source: String, target: String) -> String {
        let sourceName = languageName(source)
        let targetName = languageName(target)
        var instructions = """
            You are an experienced translator of manga, manhwa and comics from \(sourceName) into \(targetName).
            The input is the OCR text of the speech bubbles and captions of one page, numbered in reading order. \
            It can contain OCR mistakes, and a sentence can continue in the next bubble.
            Write \(targetName) like a professional comic translation: natural spoken language and idioms \
            instead of literal translations, with correct grammar.

            """
        if target == "de" {
            instructions += """
                Characters talk to each other with "du". Use "Sie" only for strangers in formal situations and for instructions \
                in books or signs.

                """
        } else {
            instructions += "Address people formally or informally the way a professional \(targetName) comic translation would.\n"
        }
        instructions += """
            Keep the tone (casual, emotional, funny, rude), names, honorifics and made-up terms. \
            Keep each translation about as short as the original. \
            Stuttering repeats the start of the translated word, not of the original one \
            (e.g. "E-EITHER WAY" becomes "J-JEDENFALLS" in German).

            """
        if source == "en" && target == "de" {
            let example = [
                ("Yeah, yeah.", "Jaja."),
                ("Make sure you eat", "Sieh zu, dass du"),
                ("everything, okay?", "alles aufisst, ja?"),
                ("What the hell are you doing?!", "Was zum Teufel machst du da?!")
            ]
            let input = example.enumerated().map { "\($0 + 1): \($1.0)" }
            let output = example.enumerated().map { "\($0 + 1): \($1.1)" }
            instructions += "\nExample input:\n" + input.joined(separator: "\n")
                + "\nExample output:\n" + output.joined(separator: "\n") + "\n"
        }
        instructions += """

            Answer only with the translations, one line per number in the same format ("1: ..."). \
            OCR sometimes splits the lines of one bubble into several numbers. If you translate such a number \
            together with the one before it, write it with nothing after the colon, e.g. "3:". \

            """
        instructions += """
            Only do this within the same speech bubble; never put the translation of one bubble on another bubble's number. \
            If a number isn't lettering (OCR noise from the artwork, a watermark, scanlator credits, a page number), \
            write it unchanged. Short exclamations and questions in bubbles are lettering, translate them. \
            Don't add notes or explanations.
            """
        return instructions
    }

    /// Builds the prompt for one page: earlier lines for context, then the numbered bubbles to translate.
    static func languageModelPrompt(texts: [String], context: [(source: String, target: String)]) -> String {
        func singleLine(_ text: String) -> String {
            text.split(whereSeparator: \.isNewline).joined(separator: " ")
        }
        var prompt = ""
        if !context.isEmpty {
            prompt += "Earlier lines of the same comic, for context only:\n"
            for line in context {
                prompt += "\(singleLine(line.source)) => \(singleLine(line.target))\n"
            }
            prompt += "\n"
        }
        prompt += "Translate these speech bubbles:\n"
        for (index, text) in texts.enumerated() {
            prompt += "\(index + 1): \(singleLine(text))\n"
        }
        return prompt
    }

    /// Parses "1: text" lines (also "1.", "1)", "[1]") from the model output.
    /// Returns one entry per number from 1 to `count`, nil where the model gave no translation.
    /// An empty translation ("3:") means the text was translated together with the one before it.
    static func parseNumberedLines(_ output: String, count: Int) -> [String?] {
        var results: [Int: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            var rest = Substring(line.trimmingCharacters(in: .whitespaces))
            let isBracketed = rest.first == "["
            if isBracketed {
                rest = rest.dropFirst()
            }
            let digits = rest.prefix(while: \.isNumber)
            guard let number = Int(digits) else { continue }
            rest = rest.dropFirst(digits.count)
            if isBracketed {
                guard rest.first == "]" else { continue }
                rest = rest.dropFirst()
                if let separator = rest.first, ":.)-".contains(separator) {
                    rest = rest.dropFirst()
                }
            } else {
                guard let separator = rest.first, ":.)-".contains(separator) else { continue }
                rest = rest.dropFirst()
            }
            let text = rest
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"„“”"))
                .trimmingCharacters(in: .whitespaces)
            if (1...max(count, 1)).contains(number) {
                results[number] = text
            }
        }
        return (0..<count).map { results[$0 + 1] }
    }

    /// Whether a block's translation is empty but no translated block's area (see `translationAreas`) covers it:
    /// the model left it out, e.g. a sound effect OCR cut short, so its lettering is better kept than erased.
    static func isLeftOut(_ index: Int, blocks: [Block], translations: [String], areas: [CGRect]) -> Bool {
        func isEmpty(_ index: Int) -> Bool {
            translations[index].trimmingCharacters(in: .whitespaces).isEmpty
        }
        return isEmpty(index) && !blocks.indices.contains { $0 != index && !isEmpty($0) && areas[$0].intersects(blocks[index].rect) }
    }

    /// The areas the translations can use: a block with an empty translation (translated together with another one,
    /// see `parseNumberedLines`) gives its area to the closest translated block before it, or else after it,
    /// if it's near and lettered alike (not a large sound effect next to a bubble).
    static func translationAreas(blocks: [Block], translations: [String]) -> [CGRect] {
        func isEmpty(_ index: Int) -> Bool {
            translations[index].trimmingCharacters(in: .whitespaces).isEmpty
        }
        var areas = blocks.map(\.rect)
        for index in blocks.indices where isEmpty(index) {
            let neighbors = Array((0..<index).reversed()) + Array((index + 1)..<blocks.count)
            guard let target = neighbors.first(where: { !isEmpty($0) }) else { continue }
            let smaller = min(blocks[index].lineHeight, blocks[target].lineHeight)
            let distance = 2 * smaller
            if
                max(blocks[index].lineHeight, blocks[target].lineHeight) <= 2 * smaller,
                areas[target].insetBy(dx: -distance, dy: -distance).intersects(blocks[index].rect)
            {
                areas[target] = areas[target].union(blocks[index].rect)
            }
        }
        return areas
    }
}

// MARK: - Lettering

extension PageTranslationLayout {
    /// Splits a recognized line, given as its words, where its words aren't on one line: Vision sometimes reads
    /// lettering next to a bubble's first line as part of it, e.g. a sound effect above it in larger letters.
    static func splitLine(words: [Line]) -> [Line] {
        func isOnSameLine(_ first: Line, _ second: Line) -> Bool {
            let height = min(first.rect.height, second.rect.height)
            let overlap = min(first.rect.maxY, second.rect.maxY) - max(first.rect.minY, second.rect.minY)
            return max(first.rect.height, second.rect.height) <= 1.8 * height && overlap >= 0.5 * height
        }
        var runs: [[Line]] = []
        for word in words {
            if let last = runs.last?.last, isOnSameLine(last, word) {
                runs[runs.count - 1].append(word)
            } else {
                runs.append([word])
            }
        }
        return runs.map { run in
            Line(text: run.map(\.text).joined(separator: " "), rect: run.dropFirst().reduce(run[0].rect) { $0.union($1.rect) })
        }
    }

    /// Whether a recognized line can be lettering: not speed lines, drips or hatching read as "IIl1|" or "/!",
    /// nor a line far too wide for its number of characters, nor a scanlation watermark with a web address.
    /// A lone "I" can be a line of a narrow bubble, see `keptLines`.
    static func isPlausible(_ line: Line) -> Bool {
        let characters = line.text.filter { $0.isLetter || $0.isNumber || $0 == "|" }
        let thin = characters.filter { "Il1|i".contains($0) }.count
        let isStrokes = line.text != "I" && line.text.allSatisfy { $0.isWhitespace || "Il1|i/\\!'".contains($0) }
        let widthPerCharacter = line.rect.width / CGFloat(max(1, line.text.count)) / max(1, line.rect.height)
        return line.text.contains { $0.isLetter || $0.isNumber } && !isStrokes
            && !(characters.count >= 3 && thin * 10 >= characters.count * 7) && widthPerCharacter <= 2.5
            && !containsWebAddress(line.text)
    }

    /// Whether the text contains a web address, like the watermarks and credits of scanlation groups
    /// ("discord.gg/abc", "READ AT WWW.SITE.COM").
    static func containsWebAddress(_ text: String) -> Bool {
        text.lowercased().split(whereSeparator: \.isWhitespace).contains { word in
            let host = (word.split(separator: "/").first ?? word).trimmingCharacters(in: .punctuationCharacters)
            let parts = host.split(separator: ".", omittingEmptySubsequences: false)
            let isDomain = parts.count >= 2 && !parts.contains { $0.isEmpty }
                && (parts[0] == "www" || ["com", "net", "org", "gg", "io"].contains(parts[parts.count - 1]))
            return isDomain || word.contains("://")
        }
    }

    /// The recognized lines to translate: certain ones, and uncertain ones (often stylized lettering, or a lone letter
    /// like "I" in a narrow bubble, which can also be a stroke of the artwork) only as lines of a bubble with certain ones,
    /// also through other uncertain lines of it.
    static func keptLines(_ recognized: [(line: Line, confidence: Float)]) -> [Line] {
        func isCertain(_ item: (line: Line, confidence: Float)) -> Bool {
            item.confidence >= 0.4 && item.line.text.filter { $0.isLetter || $0.isNumber }.count >= 2
        }
        var kept = recognized.filter(isCertain).map(\.line)
        var uncertain = recognized.filter { !isCertain($0) }.map(\.line)
        while let index = uncertain.firstIndex(where: { line in kept.contains { belongTogether($0, line) || belongTogether(line, $0) } }) {
            kept.append(uncertain.remove(at: index))
        }
        return kept
    }

    /// Regions to read text in again: the rects of text, padded by their height, and merged where they overlap,
    /// so the words and lines of one bubble are read together.
    static func textRegions(_ rects: [CGRect], in bounds: CGRect) -> [CGRect] {
        var regions = rects.map { $0.insetBy(dx: -$0.height, dy: -0.5 * $0.height) }
        var merged = true
        while merged {
            merged = false
            for index in regions.indices.reversed() {
                if let other = regions.indices.first(where: { $0 < index && regions[$0].intersects(regions[index]) }) {
                    regions[other] = regions[other].union(regions.remove(at: index))
                    merged = true
                }
            }
        }
        return regions.map { $0.intersection(bounds).integral }.filter { !$0.isEmpty }
    }

    /// The parts of an image to recognize text in one at a time, at most twice as tall as wide: Vision handles images
    /// many times taller than wide (webtoon strips) badly, small lettering gets lost. Parts overlap by a quarter of the width,
    /// and each keeps only the lines with their center in its `core`, so every line is read once and whole.
    static func recognitionParts(imageSize: CGSize) -> [(rect: CGRect, core: Range<CGFloat>)] {
        let width = imageSize.width
        let height = imageSize.height
        guard width > 0, height > 2 * width else { return [(CGRect(origin: .zero, size: imageSize), 0..<height)] }
        let count = Int((height / (1.5 * width)).rounded(.up))
        let margin = (width / 4).rounded()
        return (0..<count).map { index in
            let top = (height * CGFloat(index) / CGFloat(count)).rounded()
            let bottom = (height * CGFloat(index + 1) / CGFloat(count)).rounded()
            let minY = max(0, top - margin)
            let maxY = min(height, bottom + margin)
            return (CGRect(x: 0, y: minY, width: width, height: maxY - minY), top..<bottom)
        }
    }

    /// The language to recognize lettering in: the given one as Vision names it (e.g. "en-US" for "en"),
    /// in the same script (Traditional or Simplified Chinese), or nil if Vision can't read it.
    @available(iOS 16.0, *)
    static func recognitionLanguage(for language: Locale.Language, supported: [Locale.Language]) -> Locale.Language? {
        func script(_ language: Locale.Language) -> Locale.Script? {
            Locale.Language(identifier: language.maximalIdentifier).script
        }
        let matches = supported.filter { $0.languageCode == language.languageCode }
        return matches.first { script($0) == script(language) } ?? matches.first
    }
}
