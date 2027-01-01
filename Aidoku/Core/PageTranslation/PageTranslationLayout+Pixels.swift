//
//  PageTranslationLayout+Pixels.swift
//  Aidoku
//
//  Created by atakan72 on 12/11/26.
//

import CoreGraphics
import Foundation

/// Pixel helpers for erasing lettering and matching its style. Pixels are addressed by index in a row-major grid.
extension PageTranslationLayout {
    typealias RGB = (UInt8, UInt8, UInt8)

    /// How much each color component may differ for two colors to count as the same, e.g. background and anti-aliasing.
    static let colorTolerance = 40

    static func isSimilar(_ color: RGB, _ other: RGB, tolerance: Int = colorTolerance) -> Bool {
        abs(Int(color.0) - Int(other.0)) <= tolerance
            && abs(Int(color.1) - Int(other.1)) <= tolerance
            && abs(Int(color.2) - Int(other.2)) <= tolerance
    }

    // MARK: - Speech Bubbles

    /// Edges of a window of the page that are open (inside the page), in the order top, left, bottom, right.
    struct OpenEdges {
        var top = true
        var left = true
        var bottom = true
        var right = true
    }

    /// The inside of the speech bubble around a text block, in a window of the page (row-major, `width` × `height`):
    /// the background-colored pixels connected to the text, the lettering they enclose, and the text rect itself.
    /// Returns nil if the background isn't enclosed by an outline within the window (text on artwork or a plain page),
    /// where the page's own edges count as closed. Gaps in the outline up to `2 * gapRadius` pixels wide are closed.
    static func bubbleMask(
        width: Int,
        height: Int,
        textRect: CGRect,
        openEdges: OpenEdges = .init(),
        gapRadius: Int = 1,
        isBackground: (Int) -> Bool
    ) -> [Bool]? {
        let count = width * height
        guard count > 0 else { return nil }
        let textMinX = max(0, Int(textRect.minX))
        let textMaxX = min(width, Int(textRect.maxX.rounded(.up)))
        let textMinY = max(0, Int(textRect.minY))
        let textMaxY = min(height, Int(textRect.maxY.rounded(.up)))
        guard textMinX < textMaxX, textMinY < textMaxY else { return nil }

        let background = (0..<count).map(isBackground)
        // anti-aliasing, JPEG artifacts or thin strokes can leave small gaps in an outline, so the fill only passes pixels
        // with nothing but background within `gapRadius`, except near the text, where it passes between the letters
        let isClear = dilate(background.map { !$0 }, width: width, height: height, radius: gapRadius).map { !$0 }
        let nearTextX = max(0, textMinX - gapRadius)..<min(width, textMaxX + gapRadius)
        let nearTextY = max(0, textMinY - gapRadius)..<min(height, textMaxY + gapRadius)
        func isOpen(_ index: Int) -> Bool {
            background[index] && (isClear[index] || nearTextX.contains(index % width) && nearTextY.contains(index / width))
        }

        // background pixels connected to the background between the letters
        var inside = [Bool](repeating: false, count: count)
        var stack: [Int] = []
        for y in textMinY..<textMaxY {
            for x in textMinX..<textMaxX where background[y * width + x] {
                inside[y * width + x] = true
                stack.append(y * width + x)
            }
        }
        guard !stack.isEmpty else { return nil }
        /// Calls `body` with the indices of the pixels left, right, above and below.
        func forEachNeighbor(of index: Int, _ body: (Int) -> Void) {
            let x = index % width
            if x > 0 { body(index - 1) }
            if x < width - 1 { body(index + 1) }
            if index >= width { body(index - width) }
            if index < count - width { body(index + width) }
        }
        while let index = stack.popLast() {
            let x = index % width
            let y = index / width
            if (y == 0 && openEdges.top) || (x == 0 && openEdges.left)
                || (y == height - 1 && openEdges.bottom) || (x == width - 1 && openEdges.right)
            {
                return nil // leaks out of the window, so there's no bubble around the text
            }
            forEachNeighbor(of: index) { neighbor in
                if !inside[neighbor] && isOpen(neighbor) {
                    inside[neighbor] = true
                    stack.append(neighbor)
                }
            }
        }
        // then up to the outline: everything within `gapRadius` of a clear pixel is background, so this doesn't cross it
        let rim = dilate(inside.indices.map { inside[$0] && isClear[$0] }, width: width, height: height, radius: gapRadius)
        for index in rim.indices where rim[index] {
            inside[index] = true
        }

        // everything not reachable from the window's edges without crossing the bubble is lettering inside it
        var outside = [Bool](repeating: false, count: count)
        for index in 0..<count {
            let x = index % width
            let y = index / width
            if (x == 0 || y == 0 || x == width - 1 || y == height - 1) && !inside[index] {
                outside[index] = true
                stack.append(index)
            }
        }
        while let index = stack.popLast() {
            forEachNeighbor(of: index) { neighbor in
                if !inside[neighbor] && !outside[neighbor] {
                    outside[neighbor] = true
                    stack.append(neighbor)
                }
            }
        }
        for index in 0..<count where !outside[index] {
            inside[index] = true
        }
        // lettering touching the outline isn't enclosed, so always include the text itself
        for y in textMinY..<textMaxY {
            for x in textMinX..<textMaxX {
                inside[y * width + x] = true
            }
        }
        return inside
    }

    /// Grows the mask by `radius` pixels in every direction.
    static func dilate(_ mask: [Bool], width: Int, height: Int, radius: Int) -> [Bool] {
        guard radius > 0 else { return mask }
        var horizontal = mask
        for y in 0..<height {
            for x in 0..<width where mask[y * width + x] {
                for nx in max(0, x - radius)...min(width - 1, x + radius) {
                    horizontal[y * width + nx] = true
                }
            }
        }
        var result = horizontal
        for y in 0..<height {
            for x in 0..<width where horizontal[y * width + x] {
                for ny in max(0, y - radius)...min(height - 1, y + radius) {
                    result[ny * width + x] = true
                }
            }
        }
        return result
    }

    /// Replaces the masked pixels with colors interpolated from the nearest unmasked pixels in their row and column
    /// that `canSample` accepts, which keeps paper textures and gradients around erased lettering intact.
    /// Pixels without such neighbors get the fallback color.
    static func inpaint(
        width: Int,
        height: Int,
        mask: [Bool],
        fallback: (UInt8, UInt8, UInt8),
        canSample: (Int) -> Bool = { _ in true },
        color: (Int) -> (UInt8, UInt8, UInt8),
        setColor: (Int, (UInt8, UInt8, UInt8)) -> Void
    ) {
        // the sums are only kept for the masked pixels' bounding box, as lettering covers a small part of a large window
        var minX = width, minY = height, maxX = -1, maxY = -1
        for index in mask.indices where mask[index] {
            minX = min(minX, index % width)
            maxX = max(maxX, index % width)
            minY = min(minY, index / width)
            maxY = max(maxY, index / width)
        }
        guard maxX >= 0 else { return }
        let boxWidth = maxX - minX + 1
        func boxIndex(_ index: Int) -> Int {
            (index / width - minY) * boxWidth + index % width - minX
        }
        var sums = [(Double, Double, Double)](repeating: (0, 0, 0), count: boxWidth * (maxY - minY + 1))
        var weights = [Double](repeating: 0, count: sums.count)
        /// Interpolates each run of masked pixels along a line of `length` pixels, addressed by `index`.
        func interpolate(length: Int, index: (Int) -> Int) {
            var position = 0
            while position < length {
                guard mask[index(position)] else {
                    position += 1
                    continue
                }
                let start = position
                while position < length && mask[index(position)] {
                    position += 1
                }
                let before = start > 0 && canSample(index(start - 1)) ? color(index(start - 1)) : nil
                let after = position < length && canSample(index(position)) ? color(index(position)) : nil
                guard let first = before ?? after, let last = after ?? before else { continue }
                // a run with a sample on one side only (e.g. at an edge) just repeats that pixel, so it counts little
                let weight = before != nil && after != nil ? 1 : 0.1
                let span = position - start + 1
                for step in start..<position {
                    let fraction = Double(step - start + 1) / Double(span)
                    func mix(_ a: UInt8, _ b: UInt8) -> Double {
                        weight * (Double(a) * (1 - fraction) + Double(b) * fraction)
                    }
                    let target = boxIndex(index(step))
                    sums[target].0 += mix(first.0, last.0)
                    sums[target].1 += mix(first.1, last.1)
                    sums[target].2 += mix(first.2, last.2)
                    weights[target] += weight
                }
            }
        }
        for y in minY...maxY {
            interpolate(length: width) { y * width + $0 }
        }
        for x in minX...maxX {
            interpolate(length: height) { $0 * width + x }
        }
        for index in mask.indices where mask[index] {
            let weight = weights[boxIndex(index)]
            if weight > 0 {
                func mean(_ sum: Double) -> UInt8 {
                    UInt8(min(255, max(0, (sum / weight).rounded())))
                }
                let sum = sums[boxIndex(index)]
                setColor(index, (mean(sum.0), mean(sum.1), mean(sum.2)))
            } else {
                setColor(index, fallback)
            }
        }
    }

    /// The largest rect centered in the bubble mask around `point`, or nil if the point isn't inside.
    static func inscribedRect(in mask: [Bool], width: Int, height: Int, around point: CGPoint) -> CGRect? {
        var centerX = min(max(Int(point.x), 0), width - 1)
        var centerY = min(max(Int(point.y), 0), height - 1)
        guard mask.count == width * height, mask[centerY * width + centerX] else { return nil }

        func horizontalRun(_ y: Int) -> (left: Int, right: Int)? {
            guard mask[y * width + centerX] else { return nil }
            var left = centerX
            var right = centerX
            while left > 0 && mask[y * width + left - 1] { left -= 1 }
            while right < width - 1 && mask[y * width + right + 1] { right += 1 }
            return (left, right)
        }
        // center on the bubble rather than on the text
        if let run = horizontalRun(centerY) {
            centerX = (run.left + run.right) / 2
        }
        var top = centerY
        var bottom = centerY
        while top > 0 && mask[(top - 1) * width + centerX] { top -= 1 }
        while bottom < height - 1 && mask[(bottom + 1) * width + centerX] { bottom += 1 }
        centerY = (top + bottom) / 2

        var best = CGRect.zero
        var halfWidth = Int.max
        var distance = 0
        while centerY - distance >= 0, centerY + distance < height {
            guard
                let upper = horizontalRun(centerY - distance),
                let lower = horizontalRun(centerY + distance)
            else { break }
            halfWidth = min(
                halfWidth,
                centerX - upper.left, upper.right - centerX,
                centerX - lower.left, lower.right - centerX
            )
            let rect = CGRect(
                x: centerX - halfWidth,
                y: centerY - distance,
                width: 2 * halfWidth + 1,
                height: 2 * distance + 1
            )
            if rect.width * rect.height > best.width * best.height {
                best = rect
            }
            distance += 1
        }
        return best.isEmpty ? nil : best
    }

    // MARK: - Lettering

    /// Estimates the background behind text in a rect by interpolating the rect's border pixels inward,
    /// which follows gradients that a single median color can't. `interior` is what's estimated (by default all but the border).
    /// The border is averaged over a few pixels along it, so noise or paper texture in it doesn't turn into stripes.
    /// Border pixels that can't be sampled (e.g. lettering crossing the border) are left out.
    static func borderInterpolation(
        width: Int,
        height: Int,
        interior: [Bool]? = nil,
        canSample: (Int) -> Bool = { _ in true },
        color: (Int) -> RGB
    ) -> [RGB] {
        var result = (0..<width * height).map(color)
        let interior = interior ?? (0..<width * height).map { index in
            let x = index % width
            let y = index / width
            return x > 0 && y > 0 && x < width - 1 && y < height - 1
        }
        let radius = 3
        func smoothed(_ index: Int) -> RGB? {
            let x = index % width
            let y = index / width
            let isRow = y == 0 || y == height - 1
            var sum = (0, 0, 0)
            var count = 0
            for offset in -radius...radius {
                let sampleX = isRow ? x + offset : x
                let sampleY = isRow ? y : y + offset
                let sample = sampleY * width + sampleX
                guard sampleX >= 0, sampleX < width, sampleY >= 0, sampleY < height, !interior[sample], canSample(sample) else {
                    continue
                }
                let color = color(sample)
                sum = (sum.0 + Int(color.0), sum.1 + Int(color.1), sum.2 + Int(color.2))
                count += 1
            }
            guard count > 0 else { return nil }
            return (UInt8(sum.0 / count), UInt8(sum.1 / count), UInt8(sum.2 / count))
        }
        inpaint(
            width: width,
            height: height,
            mask: interior,
            fallback: result.first ?? (255, 255, 255),
            canSample: { smoothed($0) != nil },
            color: { smoothed($0) ?? color($0) },
            setColor: { result[$0] = $1 }
        )
        return result
    }

    /// The lettering of a text block: ink pixels connected (also diagonally) to ink inside `seedRect`,
    /// within `bound` if given. This also catches parts of glyphs outside a too tight OCR rect.
    static func connectedInk(
        width: Int,
        height: Int,
        seedRect: CGRect,
        bound: [Bool]?,
        isInk: (Int) -> Bool
    ) -> [Bool] {
        var ink = [Bool](repeating: false, count: width * height)
        var stack: [Int] = []
        func visit(_ index: Int) {
            guard !ink[index], bound?[index] ?? true, isInk(index) else { return }
            ink[index] = true
            stack.append(index)
        }
        let minX = max(0, Int(seedRect.minX))
        let maxX = min(width, Int(seedRect.maxX.rounded(.up)))
        let minY = max(0, Int(seedRect.minY))
        let maxY = min(height, Int(seedRect.maxY.rounded(.up)))
        if minX < maxX && minY < maxY {
            for y in minY..<maxY {
                for x in minX..<maxX {
                    visit(y * width + x)
                }
            }
        }
        while let index = stack.popLast() {
            let x = index % width
            let y = index / width
            for neighborY in max(0, y - 1)...min(height - 1, y + 1) {
                for neighborX in max(0, x - 1)...min(width - 1, x + 1) {
                    visit(neighborY * width + neighborX)
                }
            }
        }
        return ink
    }

    /// The size of lettering and the thickness of its strokes relative to its height.
    struct InkMetrics: Equatable {
        var width: Int
        var height: Int
        var strokeRatio: Double
    }

    /// Measures the ink of a mask, optionally only inside `rect`: the size of its bounding box, and its stroke width
    /// (twice its area over its outline length) relative to its height. Returns nil without ink.
    static func inkMetrics(_ mask: [Bool], width: Int, height: Int, in rect: CGRect? = nil) -> InkMetrics? {
        let rect = (rect ?? CGRect(x: 0, y: 0, width: width, height: height))
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !rect.isNull, !rect.isEmpty else { return nil }
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        var area = 0
        var outline = 0
        for y in Int(rect.minY)..<Int(rect.maxY.rounded(.up)) {
            for x in Int(rect.minX)..<Int(rect.maxX.rounded(.up)) where mask[y * width + x] {
                area += 1
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
                let isEdge = x == 0 || y == 0 || x == width - 1 || y == height - 1
                    || !mask[y * width + x - 1] || !mask[y * width + x + 1]
                    || !mask[(y - 1) * width + x] || !mask[(y + 1) * width + x]
                if isEdge {
                    outline += 1
                }
            }
        }
        guard area > 0, outline > 0 else { return nil }
        let inkHeight = maxY - minY + 1
        return InkMetrics(
            width: maxX - minX + 1,
            height: inkHeight,
            strokeRatio: 2 * Double(area) / Double(outline) / Double(inkHeight)
        )
    }

    /// The color of lettering: the most common color of its ink, which leaves out anti-aliased edges
    /// as well as outlines and highlights in another color. Nil without ink.
    static func inkColor(_ colors: [RGB], background: RGB) -> RGB? {
        guard !colors.isEmpty else { return nil }
        // colors in steps of 32, of which the most common one is the fill, or the one standing out more
        func bucket(_ color: RGB) -> Int {
            (Int(color.0) / 32) << 16 | (Int(color.1) / 32) << 8 | Int(color.2) / 32
        }
        let buckets = Dictionary(grouping: colors, by: bucket)
        guard let fill = buckets.values.max(by: { first, second in
            first.count != second.count ? first.count < second.count : distance(first[0], background) < distance(second[0], background)
        }) else { return nil }
        // also from similar colors just across a step
        let mean = (
            UInt8(fill.map { Int($0.0) }.reduce(0, +) / fill.count),
            UInt8(fill.map { Int($0.1) }.reduce(0, +) / fill.count),
            UInt8(fill.map { Int($0.2) }.reduce(0, +) / fill.count)
        )
        let core = colors.filter { isSimilar($0, mean) }
        return (median(core.map(\.0)), median(core.map(\.1)), median(core.map(\.2)))
    }

    /// Lettering in two colors: strokes surrounded by a band of another color, which lies between them and the background.
    struct Band {
        var stroke: RGB
        var color: RGB
        /// The average width of the band in pixels.
        var width: CGFloat
        /// Whether it's a glow, wider than an outline and fading out.
        var isGlow: Bool
    }

    /// The band around lettering, if its ink has a second color besides the strokes that touches the background much more
    /// than the strokes: a glow several pixels wide, or a black or white outline, not anti-aliased edges. Nil without one.
    static func band(_ ink: [Bool], width: Int, height: Int, background: RGB, color: (Int) -> RGB) -> Band? {
        let indices = ink.indices.filter { ink[$0] }
        let colors = indices.map(color)
        guard
            let first = inkColor(colors, background: background),
            let second = inkColor(colors.filter { !isSimilar($0, first) }, background: background)
        else { return nil }
        let firstMask = ink.indices.map { ink[$0] && isSimilar(color($0), first) }
        let secondMask = ink.indices.map { ink[$0] && isSimilar(color($0), second) && !firstMask[$0] }
        func count(_ mask: [Bool]) -> Int {
            mask.reduce(0) { $1 ? $0 + 1 : $0 }
        }
        func touches(_ index: Int, _ mask: [Bool]) -> Bool {
            let x = index % width
            let y = index / width
            return x > 0 && mask[index - 1] || x < width - 1 && mask[index + 1]
                || y > 0 && mask[index - width] || y < height - 1 && mask[index + width]
        }
        let outside = ink.map { !$0 }
        // the share of a color's pixels next to the background
        func edgeShare(_ mask: [Bool]) -> Double {
            let total = count(mask)
            return total == 0 ? 0 : Double(ink.indices.filter { mask[$0] && touches($0, outside) }.count) / Double(total)
        }
        let firstShare = edgeShare(firstMask)
        let secondShare = edgeShare(secondMask)
        guard firstShare * 3 <= secondShare || secondShare * 3 <= firstShare else { return nil }
        let firstIsStroke = firstShare < secondShare
        let stroke = firstIsStroke ? firstMask : secondMask
        let band = firstIsStroke ? secondMask : firstMask
        let bandCount = count(band)
        let strokeCount = count(stroke)
        let strokeColor = firstIsStroke ? first : second
        let bandColor = firstIsStroke ? second : first
        // a glow is a large part of the ink, and most of it isn't right next to the strokes
        let nearStroke = dilate(stroke, width: width, height: height, radius: 1)
        let isGlow = ink.indices.filter { band[$0] && !nearStroke[$0] }.count * 2 >= bandCount
        // an outline is black or white and stands out from the strokes, unlike their anti-aliased edges
        func isExtreme(_ value: UInt8) -> Bool {
            value <= 60 || value >= 200
        }
        let isOutline = [bandColor.0, bandColor.1, bandColor.2].allSatisfy(isExtreme)
            && max(bandColor.0, bandColor.1, bandColor.2) - min(bandColor.0, bandColor.1, bandColor.2) <= 40
            && !isBlend(bandColor, of: strokeColor, background)
            && distance(bandColor, strokeColor) >= 240
        guard bandCount * 5 >= indices.count, strokeCount * 10 >= indices.count, isGlow || isOutline else { return nil }
        let notStroke = stroke.map { !$0 }
        let strokeEdge = ink.indices.filter { stroke[$0] && touches($0, notStroke) }.count
        return Band(stroke: strokeColor, color: bandColor, width: CGFloat(bandCount) / CGFloat(max(1, strokeEdge)), isGlow: isGlow)
    }

    /// The sum of the differences of the color components.
    static func distance(_ color: RGB, _ other: RGB) -> Int {
        abs(Int(color.0) - Int(other.0)) + abs(Int(color.1) - Int(other.1)) + abs(Int(color.2) - Int(other.2))
    }

    /// Whether a color is a mix of two others, like the anti-aliased edge of lettering between it and the background.
    static func isBlend(_ color: RGB, of first: RGB, _ second: RGB) -> Bool {
        (0...20).contains { step in
            let share = Double(step) / 20
            func mix(_ value: UInt8, _ other: UInt8) -> UInt8 {
                UInt8((Double(value) * (1 - share) + Double(other) * share).rounded())
            }
            return isSimilar(color, (mix(first.0, second.0), mix(first.1, second.1), mix(first.2, second.2)))
        }
    }

    /// Where lettering changes from the color of its first lines to that of its last ones, as a fraction of its lines,
    /// if each line is one of the two colors, e.g. black and the color of a few highlighted words. Nil if they're shaded gradually.
    static func colorChange(lineColors: [RGB]) -> CGFloat? {
        guard let first = lineColors.first, let last = lineColors.last, !isSimilar(first, last) else { return nil }
        let firstCount = lineColors.prefix { isSimilar($0, first) }.count
        guard lineColors.dropFirst(firstCount).allSatisfy({ isSimilar($0, last) }) else { return nil }
        return CGFloat(firstCount) / CGFloat(lineColors.count)
    }

    /// The color to draw a translation in: the color of the original lettering if it stands out from the background,
    /// otherwise black or white.
    static func textColor(inkColor: RGB?, background: RGB) -> RGB {
        if let inkColor {
            let contrast = abs(Int(inkColor.0) - Int(background.0))
                + abs(Int(inkColor.1) - Int(background.1))
                + abs(Int(inkColor.2) - Int(background.2))
            if contrast >= 240 {
                return inkColor
            }
        }
        let isDark = prefersDarkText(
            red: CGFloat(background.0) / 255,
            green: CGFloat(background.1) / 255,
            blue: CGFloat(background.2) / 255
        )
        return isDark ? (0, 0, 0) : (255, 255, 255)
    }

    /// Erases `ink` (dilated by `radius`, within `region`) with `erase`, which fills a mask in from around it, then checks
    /// that no lettering connected to `seedRect` is left. If more than 2% of the rect still is, that is erased once more
    /// with a wider margin.
    static func eraseLettering(
        ink: [Bool],
        size: (width: Int, height: Int),
        seedRect: CGRect,
        region: [Bool],
        radius: Int,
        isInk: (Int) -> Bool,
        isFaint: (Int) -> Bool,
        erase: ([Bool]) -> Void
    ) {
        var ink = ink
        for pass in 0..<2 {
            if pass > 0 {
                ink = connectedInk(width: size.width, height: size.height, seedRect: seedRect, bound: region, isInk: isInk)
                guard ink.reduce(0, { $1 ? $0 + 1 : $0 }) * 50 > Int(seedRect.width * seedRect.height) else { return }
            }
            // with the anti-aliasing, JPEG ringing and outlines next to the letters, which are too faint to count as ink
            let near = dilate(ink, width: size.width, height: size.height, radius: 2 * radius + 2)
            let lettering = ink.indices.map { ink[$0] || near[$0] && isFaint($0) }
            erase(zip(dilate(lettering, width: size.width, height: size.height, radius: radius + 2 * pass), region).map { $0 && $1 })
        }
    }

    /// The slant of lettering in a rect, as horizontal shift per pixel of height (positive: leaning right, like italics).
    /// It's the shear that makes the strokes most vertical, i.e. gives the sharpest histogram of ink per column.
    static func slant(_ mask: [Bool], width: Int, height: Int, in rect: CGRect) -> Double {
        let rect = rect.intersection(CGRect(x: 0, y: 0, width: width, height: height)).integral
        guard !rect.isNull, !rect.isEmpty else { return 0 }
        let maxSlant = 0.4
        let shift = Int((maxSlant * rect.height).rounded(.up)) + 1
        var best = (slant: Double(0), score: -1)
        // the most upright slant wins ties
        for step in [0, -1, 1, -2, 2, -3, 3, -4, 4, -5, 5, -6, 6, -7, 7, -8, 8] {
            let slant = Double(step) * maxSlant / 8
            var columns = [Int](repeating: 0, count: Int(rect.width) + 2 * shift)
            for y in Int(rect.minY)..<Int(rect.maxY) {
                let offset = slant * (Double(y) - Double(rect.midY))
                for x in Int(rect.minX)..<Int(rect.maxX) where mask[y * width + x] {
                    columns[Int((Double(x - Int(rect.minX)) + offset).rounded()) + shift] += 1
                }
            }
            let score = columns.reduce(0) { $0 + $1 * $1 }
            if score > best.score {
                best = (slant, score)
            }
        }
        return best.slant
    }
}
