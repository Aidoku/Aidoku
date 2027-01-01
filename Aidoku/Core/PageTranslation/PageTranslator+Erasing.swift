//
//  PageTranslator+Erasing.swift
//  Aidoku
//
//  Created by atakan72 on 12/12/26.
//

import CoreGraphics

@available(iOS 18.0, *)
extension PageTranslator {
    /// The pixels of a bitmap context, with the first row at the top.
    struct Bitmap {
        let pixels: UnsafeMutablePointer<UInt8>
        let width: Int
        let height: Int
        let bytesPerRow: Int

        func color(_ x: Int, _ y: Int) -> PageTranslationLayout.RGB {
            let offset = pixelOffset(x, y)
            return (pixels[offset], pixels[offset + 1], pixels[offset + 2])
        }

        func setColor(_ x: Int, _ y: Int, _ color: PageTranslationLayout.RGB) {
            let offset = pixelOffset(x, y)
            pixels[offset] = color.0
            pixels[offset + 1] = color.1
            pixels[offset + 2] = color.2
            pixels[offset + 3] = 255
        }

        private func pixelOffset(_ x: Int, _ y: Int) -> Int {
            min(max(y, 0), height - 1) * bytesPerRow + min(max(x, 0), width - 1) * 4
        }
    }

    /// The result of erasing a text block's lettering, in a window of the page around it.
    struct Erasure {
        var window: CGRect
        /// The original lettering, one value per pixel of the window.
        var ink: [Bool]
        var inkColor: PageTranslationLayout.RGB?
        /// The color at the bottom of lettering shaded from `inkColor` at the top to another color.
        var bottomInkColor: PageTranslationLayout.RGB?
        /// Where the lines of lettering in two colors change to `bottomInkColor`, as a fraction of its lines, nil if it's shaded gradually.
        var bottomInkStart: CGFloat?
        /// A glow or outline around the lettering.
        var band: PageTranslationLayout.Band?
        /// The inside of the speech bubble around the text, if there's one.
        var bubbleArea: CGRect?
        /// Whether the bubble is a rectangle, i.e. a narration box.
        var isBox = false
        /// Whether the lettering was left as it is, as it couldn't be erased cleanly.
        var isKept = false
    }

    struct InkColors {
        var top: PageTranslationLayout.RGB?
        var bottom: PageTranslationLayout.RGB?
        var bottomStart: CGFloat?
    }

    /// The color of the lettering, or the colors of its top and bottom if it's shaded from one color to another
    /// or its lines are in two colors.
    private nonisolated static func inkColors(
        _ ink: [Bool],
        block: PageTranslationLayout.Block,
        window: CGRect,
        background: PageTranslationLayout.RGB,
        color: (Int) -> PageTranslationLayout.RGB
    ) -> InkColors {
        let width = Int(window.width)
        let indices = ink.indices.filter { ink[$0] }
        let textRect = block.rect.offsetBy(dx: -window.minX, dy: -window.minY)
        func inkColor(where isIncluded: (CGFloat) -> Bool) -> PageTranslationLayout.RGB? {
            PageTranslationLayout.inkColor(indices.filter { isIncluded(CGFloat($0 / width)) }.map(color), background: background)
        }
        let all = inkColor { _ in true }
        guard block.lines.count >= 2 else { return InkColors(top: all) }
        // e.g. a few highlighted words in another color, which then start on a line of their own
        let lineColors = block.lines.sorted { $0.rect.minY < $1.rect.minY }.compactMap { line in
            let rect = line.rect.offsetBy(dx: -window.minX, dy: -window.minY)
            return inkColor(where: { $0 >= rect.minY && $0 < rect.maxY })
        }
        if
            lineColors.count == block.lines.count,
            let start = PageTranslationLayout.colorChange(lineColors: lineColors),
            let top = lineColors.first,
            let bottom = lineColors.last
        {
            return InkColors(top: top, bottom: bottom, bottomStart: start)
        }
        // the lines of a bubble shaded together, e.g. from black to red
        guard
            let top = inkColor(where: { $0 < textRect.minY + textRect.height / 3 }),
            let bottom = inkColor(where: { $0 >= textRect.maxY - textRect.height / 3 }),
            !PageTranslationLayout.isSimilar(top, bottom)
        else { return InkColors(top: all) }
        return InkColors(top: top, bottom: bottom)
    }

    /// The recognized lines of a block, padded slightly, as a mask of the window.
    private nonisolated static func linesMask(_ block: PageTranslationLayout.Block, window: CGRect) -> [Bool] {
        let padding = 0.15 * block.lineHeight
        let lines = block.lines.map { $0.rect.insetBy(dx: -padding, dy: -padding).offsetBy(dx: -window.minX, dy: -window.minY) }
        let width = Int(window.width)
        return (0..<width * Int(window.height)).map { index in
            lines.contains { $0.contains(CGPoint(x: index % width, y: index / width)) }
        }
    }

    /// Erases lettering on a plain background: the ink connected to the text, filled in from the background around it.
    /// Also finds the speech bubble around the text, to fit the translation into its shape.
    nonisolated static func erasePlain(
        _ bitmap: Bitmap,
        block: PageTranslationLayout.Block,
        area: CGRect,
        background: PageTranslationLayout.RGB,
        requiresBubble: Bool
    ) -> Erasure? {
        let bounds = CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
        let margin = max(3 * block.lineHeight, 0.6 * max(area.width, area.height))
        let window = area.insetBy(dx: -margin, dy: -margin).intersection(bounds).integral
        let width = Int(window.width)
        let height = Int(window.height)
        func color(_ index: Int) -> PageTranslationLayout.RGB {
            bitmap.color(Int(window.minX) + index % width, Int(window.minY) + index / width)
        }
        func isBackground(_ index: Int) -> Bool {
            PageTranslationLayout.isSimilar(color(index), background)
        }
        let textRect = block.rect.offsetBy(dx: -window.minX, dy: -window.minY)
        let bubble = PageTranslationLayout.bubbleMask(
            width: width,
            height: height,
            textRect: textRect,
            openEdges: .init(
                top: window.minY > 0,
                left: window.minX > 0,
                bottom: window.maxY < bounds.maxY,
                right: window.maxX < bounds.maxX
            ),
            // gaps up to about as wide as the strokes of the lettering, which scale with the page like the outline's flaws
            gapRadius: max(1, Int((block.lineHeight * 0.05).rounded())),
            isBackground: isBackground
        )
        guard bubble != nil || !requiresBubble else { return nil }
        // without a bubble outline around it, the lettering is taken to end a bit outside the padded text area
        let nearText = area
            .insetBy(dx: -0.5 * block.lineHeight, dy: -0.5 * block.lineHeight)
            .offsetBy(dx: -window.minX, dy: -window.minY)
        var region = bubble ?? (0..<width * height).map { nearText.contains(CGPoint(x: $0 % width, y: $0 / width)) }
        // whole glyphs, also where they reach outside the recognized text rect, and in a bubble a line just above or below
        // or punctuation beside it (e.g. "!?" or "...") that OCR missed, so it isn't left under the translation
        // (blocks side by side this close have overlapping erase areas, so they were merged into one)
        let seedRect = bubble == nil ? textRect : textRect.insetBy(dx: -0.5 * block.lineHeight, dy: -block.lineHeight)
        var ink = PageTranslationLayout.connectedInk(width: width, height: height, seedRect: seedRect, bound: region) {
            !isBackground($0)
        }
        // ink reaching the edge of that area is artwork or an outline the lettering touches, so then only the lines are erased
        let inside = nearText.insetBy(dx: 1.5, dy: 1.5)
        if bubble == nil, ink.indices.contains(where: { ink[$0] && !inside.contains(CGPoint(x: $0 % width, y: $0 / width)) }) {
            region = linesMask(block, window: window)
            ink = PageTranslationLayout.connectedInk(width: width, height: height, seedRect: textRect, bound: region) {
                !isBackground($0)
            }
        }
        let band = PageTranslationLayout.band(ink, width: width, height: height, background: background, color: color)
        let lettering = band.map { InkColors(top: $0.stroke) }
            ?? Self.inkColors(ink, block: block, window: window, background: background, color: color)
        PageTranslationLayout.eraseLettering(
            ink: ink,
            size: (width, height),
            seedRect: seedRect,
            region: region,
            // also the faint outside of a glow
            radius: max(1, Int((block.lineHeight * 0.08).rounded())) + Int((band.flatMap { $0.isGlow ? $0.width : nil } ?? 0).rounded()),
            isInk: { !isBackground($0) },
            isFaint: { !PageTranslationLayout.isSimilar(color($0), background, tolerance: PageTranslationLayout.colorTolerance / 3) },
            erase: { mask in
                PageTranslationLayout.inpaint(
                    width: width,
                    height: height,
                    mask: mask,
                    fallback: background,
                    canSample: isBackground,
                    color: color,
                    setColor: { bitmap.setColor(Int(window.minX) + $0 % width, Int(window.minY) + $0 / width, $1) }
                )
            }
        )

        let bubbleArea = bubble.flatMap { bubble in
            PageTranslationLayout.inscribedRect(
                in: bubble,
                width: width,
                height: height,
                around: CGPoint(x: textRect.midX, y: textRect.midY)
            )
        }.map { rect in
            let inset = block.lineHeight * 0.25
            return rect.offsetBy(dx: window.minX, dy: window.minY).insetBy(dx: inset, dy: inset)
        }
        // a narration box fills its bounding rect
        let isBox = bubble.map { bubble in
            var minX = width, minY = height, maxX = 0, maxY = 0, count = 0
            for index in bubble.indices where bubble[index] {
                minX = min(minX, index % width)
                maxX = max(maxX, index % width)
                minY = min(minY, index / width)
                maxY = max(maxY, index / width)
                count += 1
            }
            return count * 10 >= (maxX - minX + 1) * (maxY - minY + 1) * 9
        } ?? false
        return Erasure(
            window: window,
            ink: ink,
            inkColor: lettering.top,
            bottomInkColor: lettering.bottom,
            bottomInkStart: lettering.bottomStart,
            band: band,
            bubbleArea: bubbleArea,
            isBox: isBox
        )
    }

    /// Erases lettering on a gradient or artwork: the background is estimated from the area's border,
    /// and only what differs from it is erased. Where the background isn't smooth enough for that,
    /// the recognized lines are covered with the estimate, or with `keepsDetailedLettering`, the lettering is kept,
    /// as large lettering on detailed artwork would be smeared.
    nonisolated static func eraseArtwork(
        _ bitmap: Bitmap,
        block: PageTranslationLayout.Block,
        area: CGRect,
        background: PageTranslationLayout.RGB,
        keepsDetailedLettering: Bool
    ) -> Erasure {
        let bounds = CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
        let cutEdges = (top: block.rect.minY < 0, bottom: block.rect.maxY > bounds.maxY)
        let window = area.insetBy(dx: -0.3 * block.lineHeight, dy: -0.3 * block.lineHeight).intersection(bounds).integral
        let width = Int(window.width)
        let height = Int(window.height)
        func color(_ index: Int) -> PageTranslationLayout.RGB {
            bitmap.color(Int(window.minX) + index % width, Int(window.minY) + index / width)
        }
        func setColor(_ index: Int, _ newColor: PageTranslationLayout.RGB) {
            bitmap.setColor(Int(window.minX) + index % width, Int(window.minY) + index / width, newColor)
        }
        // the edges of the page that cut the lettering are estimated too
        let interior = (0..<width * height).map { index in
            let x = index % width
            let y = index / width
            let isCutRow = (y == 0 && cutEdges.top) || (y == height - 1 && cutEdges.bottom)
            return isCutRow || x > 0 && y > 0 && x < width - 1 && y < height - 1
        }
        // on paper texture or a similar fine background, lettering and art crossing the border aren't sampled
        func isSimilarToBackground(_ index: Int) -> Bool {
            PageTranslationLayout.isSimilar(color(index), background, tolerance: 2 * PageTranslationLayout.colorTolerance)
        }
        let border = interior.indices.filter { !interior[$0] }
        let isFine = border.filter(isSimilarToBackground).count * 10 >= border.count * 9
        let estimate = PageTranslationLayout.borderInterpolation(
            width: width,
            height: height,
            interior: interior,
            canSample: isFine ? isSimilarToBackground : { _ in true },
            color: color
        )
        // inside, compared with the estimate, so a shaded background is sampled across its shades
        let canSample: (Int) -> Bool = isFine
            ? { PageTranslationLayout.isSimilar(color($0), estimate[$0], tolerance: 2 * PageTranslationLayout.colorTolerance) }
            : { _ in true }
        let textRect = block.rect.offsetBy(dx: -window.minX, dy: -window.minY)
        let ink = PageTranslationLayout.connectedInk(width: width, height: height, seedRect: textRect, bound: interior) {
            !PageTranslationLayout.isSimilar(color($0), estimate[$0])
        }
        let inkCount = ink.reduce(0) { $1 ? $0 + 1 : $0 }
        // lettering covers far less than its rect; more "ink" than that means the background has detail of its own
        guard inkCount * 2 < Int(textRect.width * textRect.height) else {
            guard !keepsDetailedLettering else {
                return Erasure(window: window, ink: ink, inkColor: nil, isKept: true)
            }
            // then only the recognized lines are covered, filled in from around them
            let lines = linesMask(block, window: window)
            let mask = interior.indices.map { interior[$0] && lines[$0] }
            PageTranslationLayout.inpaint(
                width: width,
                height: height,
                mask: mask,
                fallback: background,
                canSample: canSample,
                color: color,
                setColor: setColor
            )
            return Erasure(window: window, ink: ink, inkColor: nil)
        }
        let band = PageTranslationLayout.band(ink, width: width, height: height, background: background, color: color)
        let lettering = band.map { InkColors(top: $0.stroke) }
            ?? Self.inkColors(ink, block: block, window: window, background: background, color: color)
        PageTranslationLayout.eraseLettering(
            ink: ink,
            size: (width, height),
            seedRect: textRect,
            region: interior,
            radius: max(1, Int((block.lineHeight * 0.08).rounded())),
            isInk: { !PageTranslationLayout.isSimilar(color($0), estimate[$0]) },
            isFaint: { !PageTranslationLayout.isSimilar(color($0), estimate[$0], tolerance: PageTranslationLayout.colorTolerance / 3) },
            erase: { mask in
                PageTranslationLayout.inpaint(
                    width: width,
                    height: height,
                    mask: mask,
                    fallback: background,
                    canSample: canSample,
                    color: color,
                    setColor: setColor
                )
            }
        )
        return Erasure(
            window: window,
            ink: ink,
            inkColor: lettering.top,
            bottomInkColor: lettering.bottom,
            bottomInkStart: lettering.bottomStart,
            band: band
        )
    }
}
