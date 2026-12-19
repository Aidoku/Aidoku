//
//  PageTranslator+Fonts.swift
//  Aidoku
//
//  Created by atakan72 on 12/12/26.
//

import CoreText
import UIKit

@available(iOS 18.0, *)
extension PageTranslator {
    /// What a text block is, told apart by rules, to letter it like comics do.
    enum LetteringKind {
        case dialogue
        /// Lettering with an exclamation mark that's large or outside a bubble.
        case shout
        /// Text in a rectangular box.
        case narration
    }

    /// A font like the original lettering: a comic-like font that comes with iOS, or a system font variant.
    struct FontStyle {
        var name: String?
        var width: UIFont.Width = .standard
        var weight: UIFont.Weight = .bold
        var isItalic = false
        /// A slant for fonts without an italic, as `NSAttributedString.Key.obliqueness`.
        var obliqueness: CGFloat = 0
        /// An outline in the text color, in percent of the font size, for lettering heavier than the font.
        var extraWeight: CGFloat = 0

        /// Makes the style italic, or slants it by `slant` (shear in pixels per pixel) if the font has no italic.
        mutating func italicize(slant: Double) {
            if name == nil {
                isItalic = true
            } else {
                obliqueness = min(slant, 0.35) // the comic-like fonts have no italic
            }
        }

        func font(ofSize size: CGFloat) -> UIFont {
            let font = name.flatMap { UIFont(name: $0, size: size) } ?? UIFont.systemFont(ofSize: size, weight: weight, width: width)
            guard
                isItalic,
                let italic = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic))
            else { return font }
            return UIFont(descriptor: italic, size: size)
        }
    }

    struct FontMatch {
        var style: FontStyle
        var fontSize: CGFloat
    }

    nonisolated static let dialogueFont = "ChalkboardSE-Bold"
    nonisolated static let shoutFont = "Futura-CondensedExtraBold"

    /// Picks the font for a kind of lettering: Chalkboard SE for dialogue, Futura Condensed for shouts, and for narration
    /// (and scripts the comic fonts don't have) the system font variant whose rendering of the longest line looks most like the original lettering
    /// (first the width, by the length of the line, then the weight, by the thickness of the strokes).
    /// Italics are used if the original leans right. The font size is the one at which the letters are as tall as the original ones.
    nonisolated static func matchFont(
        block: PageTranslationLayout.Block,
        erasure: Erasure,
        kind: LetteringKind,
        text: String
    ) -> FontMatch {
        var style = switch kind {
            case .dialogue: FontStyle(name: dialogueFont)
            case .shout: FontStyle(name: shoutFont)
            case .narration: FontStyle()
        }
        // the comic fonts only have latin letters
        if let name = style.name, let font = UIFont(name: name, size: 12) {
            let characters = CTFontCopyCharacterSet(font) as CharacterSet
            if !text.unicodeScalars.allSatisfy({ characters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) }) {
                style = FontStyle()
            }
        }
        let fallback = FontMatch(style: style, fontSize: block.lineHeight * 1.05)
        let window = erasure.window
        guard
            let line = block.lines.max(by: { $0.text.count < $1.text.count }),
            let original = PageTranslationLayout.inkMetrics(
                erasure.ink,
                width: Int(window.width),
                height: Int(window.height),
                in: line.rect
                    .insetBy(dx: -0.1 * line.rect.height, dy: -0.1 * line.rect.height)
                    .offsetBy(dx: -window.minX, dy: -window.minY)
            ),
            original.height >= 10,
            CGFloat(original.height) > 0.4 * line.rect.height,
            CGFloat(original.height) < 1.5 * line.rect.height
        else { return fallback }

        let lineRect = line.rect.offsetBy(dx: -window.minX, dy: -window.minY)
        let slant = PageTranslationLayout.slant(erasure.ink, width: Int(window.width), height: Int(window.height), in: lineRect)
        if slant >= 0.1 {
            style.italicize(slant: slant)
        }

        let renderSize = min(96, max(24, CGFloat(original.height) * 1.4))
        func measure(_ style: FontStyle) -> PageTranslationLayout.InkMetrics? {
            let attributed = NSAttributedString(string: line.text, attributes: [
                .font: style.font(ofSize: renderSize),
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
            ])
            let ctLine = CTLineCreateWithAttributedString(attributed)
            let bounds = CTLineGetBoundsWithOptions(ctLine, .useGlyphPathBounds)
            let width = Int(bounds.width.rounded(.up)) + 4
            let height = Int(bounds.height.rounded(.up)) + 4
            guard
                width > 4, height > 4, width * height < 4_000_000,
                let context = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                ),
                let data = context.data
            else { return nil }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(gray: 0, alpha: 1)
            context.textPosition = CGPoint(x: 2 - bounds.minX, y: 2 - bounds.minY)
            CTLineDraw(ctLine, context)
            let pixels = data.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * height)
            let bytesPerRow = context.bytesPerRow
            // the same threshold as for the page, which counts anti-aliased edges as ink
            let mask = (0..<width * height).map { index in
                Int(pixels[index / width * bytesPerRow + index % width]) < 255 - PageTranslationLayout.colorTolerance
            }
            return PageTranslationLayout.inkMetrics(mask, width: width, height: height)
        }
        func lengthDifference(_ metrics: PageTranslationLayout.InkMetrics) -> Double {
            abs(log(Double(metrics.width) * Double(original.height) / Double(metrics.height) / Double(original.width)))
        }

        func strokeDifference(_ metrics: PageTranslationLayout.InkMetrics) -> Double {
            abs(log(metrics.strokeRatio / original.strokeRatio))
        }

        var best = measure(style).map { (style: style, metrics: $0) }
        // the comic-like fonts are used in one width and weight
        for width in [UIFont.Width.compressed, .condensed, .expanded] where style.name == nil {
            var candidate = style
            candidate.width = width
            if let metrics = measure(candidate), best.map({ lengthDifference(metrics) < lengthDifference($0.metrics) }) ?? true {
                best = (candidate, metrics)
            }
        }
        // strokes of small lettering are only a few pixels thick, too few to tell weights apart
        if let widthMatch = best, style.name == nil, original.height >= 16 {
            for weight in [UIFont.Weight.regular, .medium, .semibold, .heavy, .black] {
                var candidate = widthMatch.style
                candidate.weight = weight
                if let metrics = measure(candidate), let current = best, strokeDifference(metrics) < strokeDifference(current.metrics) {
                    best = (candidate, metrics)
                }
            }
        }
        guard var best else { return fallback }
        // the comic-like fonts are thickened to heavier lettering, by the difference in stroke width at the size they're drawn
        if style.name != nil, original.height >= 16, original.strokeRatio > 1.15 * best.metrics.strokeRatio {
            let difference = original.strokeRatio - best.metrics.strokeRatio
            best.style.extraWeight = min(4, 100 * CGFloat(difference) * CGFloat(best.metrics.height) / renderSize)
        }
        return FontMatch(
            style: best.style,
            fontSize: renderSize * CGFloat(original.height) / CGFloat(best.metrics.height)
        )
    }
}
