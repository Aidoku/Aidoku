//
//  PageTranslationLayoutTests.swift
//  Aidoku
//

import Foundation
import Testing
@testable import Aidoku

@Suite struct PageTranslationLayoutTests {
    private typealias Layout = PageTranslationLayout

    private func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat = 20) -> Layout.Line {
        .init(text: text, rect: CGRect(x: x, y: y, width: width, height: height))
    }

    // MARK: Coordinates

    @Test("Normalized bottom-left rects convert to top-left pixel rects")
    func convertCoordinates() {
        let rect = Layout.imageRect(
            fromNormalized: CGRect(x: 0.25, y: 0.75, width: 0.5, height: 0.25),
            imageSize: CGSize(width: 1000, height: 2000)
        )
        #expect(rect == CGRect(x: 250, y: 0, width: 500, height: 500))

        let bottom = Layout.imageRect(
            fromNormalized: CGRect(x: 0, y: 0, width: 1, height: 0.1),
            imageSize: CGSize(width: 100, height: 100)
        )
        #expect(abs(bottom.minY - 90) < 0.001)
        #expect(abs(bottom.height - 10) < 0.001)
    }

    // MARK: Grouping

    @Test("Stacked, centered lines form one block")
    func groupBubble() {
        let blocks = Layout.blocks(from: [
            line("TO TRANSLATE", 110, 124, 80),
            line("HELLO THERE,", 100, 100, 100),
            line("I NEED", 120, 148, 60)
        ])
        #expect(blocks.count == 1)
        #expect(blocks[0].text == "HELLO THERE, TO TRANSLATE I NEED")
        #expect(blocks[0].rect == CGRect(x: 100, y: 100, width: 100, height: 68))
        #expect(blocks[0].lineHeight == 20)
        #expect(blocks[0].isAllCaps)
    }

    @Test("Side-by-side bubbles and distant lines stay separate")
    func separateBubbles() {
        let blocks = Layout.blocks(from: [
            line("LEFT", 0, 100, 80),
            line("RIGHT", 200, 100, 80),
            line("LEFT TWO", 0, 124, 80),
            line("FAR BELOW", 0, 300, 80)
        ])
        #expect(blocks.map(\.text) == ["LEFT LEFT TWO", "RIGHT", "FAR BELOW"])
    }

    @Test("Lines with very different heights aren't merged")
    func separateSizes() {
        let blocks = Layout.blocks(from: [
            line("BOOM", 0, 0, 200, 80),
            line("small text", 0, 150, 200, 15)
        ])
        #expect(blocks.count == 2)

        // a sound effect next to a bubble isn't merged with it for being padded as much as its large letters
        let next = Layout.blocks(from: [
            line("PLEASE MAKE YOUR WAY", 100, 100, 200),
            line("TO THE SHELTER.", 120, 124, 160),
            line("CLAMOR", 0, 165, 150, 60)
        ])
        #expect(next.map(\.text) == ["PLEASE MAKE YOUR WAY TO THE SHELTER.", "CLAMOR"])
    }

    @Test("Blocks whose erased areas overlap are merged in reading order")
    func mergeOverlappingAreas() {
        // a staggered line doesn't overlap the one above horizontally, but the padded areas touch
        let staggered = Layout.blocks(from: [
            line("FIRST LINE", 100, 100, 100),
            line("SECOND LINE", 100, 125, 100),
            line("STAGGERED", 205, 150, 60)
        ])
        #expect(staggered.map(\.text) == ["FIRST LINE SECOND LINE STAGGERED"])

        // one visual line split in two by OCR
        let row = Layout.blocks(from: [
            line("WORLD!", 160, 101, 60),
            line("HELLO", 100, 100, 50)
        ])
        #expect(row.map(\.text) == ["HELLO WORLD!"])
    }

    @Test("Hyphenated words are joined across lines")
    func joinHyphenation() {
        #expect(Layout.joinLines(["THIS IS UNBELIEV-", "ABLE!"]) == "THIS IS UNBELIEVABLE!")
        #expect(Layout.joinLines(["WAIT--", "WHAT?"]) == "WAIT-- WHAT?")
        #expect(Layout.joinLines([" A ", "", "B"]) == "A B")
    }

    // MARK: Text

    @Test("All caps text converts to sentence case")
    func sentenceCase() {
        #expect(Layout.sentenceCase("HELLO THERE. I'M FINE! ARE YOU?") == "Hello there. I'm fine! Are you?")
        #expect(Layout.sentenceCase("\"WHAT?!\" HE SAID... AND I LEFT") == "\"What?!\" He said... And I left")
        #expect(Layout.sentenceCase("-- NO WAY") == "-- No way")
    }

    @Test("All caps detection")
    func allCaps() {
        #expect(Layout.isAllCaps("HELLO, WORLD!"))
        #expect(!Layout.isAllCaps("Hello, world!"))
        #expect(!Layout.isAllCaps("A"))
    }

    // MARK: Colors

    @Test("Median and text color")
    func colors() {
        #expect(Layout.median([255, 250, 0, 252, 251]) == 251)
        #expect(Layout.median([]) == 255)
        #expect(Layout.prefersDarkText(red: 1, green: 1, blue: 1))
        #expect(!Layout.prefersDarkText(red: 0.1, green: 0.1, blue: 0.2))
    }

    // MARK: Font fitting

    /// Approximates wrapped text: each character is `0.6 * fontSize` wide, lines are `1.2 * fontSize` tall.
    private func measure(_ text: String, width: CGFloat) -> (CGFloat) -> (height: CGFloat, widestWord: CGFloat) {
        { fontSize in
            let charWidth = fontSize * 0.6
            var lines = 1
            var current: CGFloat = 0
            var widest: CGFloat = 0
            for word in text.split(separator: " ") {
                let wordWidth = CGFloat(word.count) * charWidth
                widest = max(widest, wordWidth)
                if current > 0 && current + charWidth + wordWidth > width {
                    lines += 1
                    current = wordWidth
                } else {
                    current += (current > 0 ? charWidth : 0) + wordWidth
                }
            }
            return (CGFloat(lines) * fontSize * 1.2, widest)
        }
    }

    @Test("Short text keeps the maximum font size")
    func fitShortText() {
        let size = CGSize(width: 200, height: 100)
        let fontSize = Layout.fittingFontSize(maximum: 24, minimum: 10, size: size, measure: measure("HALLO", width: size.width))
        #expect(fontSize == 24)
    }

    @Test("Long text shrinks until it fits")
    func fitLongText() {
        let text = "Ich muss diesen ziemlich langen deutschen Satz unbedingt übersetzen"
        let size = CGSize(width: 150, height: 80)
        let measure = measure(text, width: size.width)
        let fontSize = Layout.fittingFontSize(maximum: 30, minimum: 6, size: size, measure: measure)
        #expect(fontSize < 30)
        #expect(fontSize >= 6)
        #expect(measure(fontSize).height <= size.height)
        #expect(measure(fontSize).widestWord <= size.width)
    }

    @Test("Text that never fits stops at the minimum size")
    func fitOverflow() {
        let text = "Donaudampfschifffahrtsgesellschaftskapitän"
        let size = CGSize(width: 60, height: 20)
        let fontSize = Layout.fittingFontSize(maximum: 30, minimum: 12, size: size, measure: measure(text, width: size.width))
        #expect(fontSize == 12)
    }

    @Test("Minimum font size never exceeds the maximum")
    func fitTinyMaximum() {
        let fontSize = Layout.fittingFontSize(maximum: 5, minimum: 12, size: .zero) { _ in (100, 100) }
        #expect(fontSize == 5)
        #expect(abs(Layout.minimumFontSize(imageWidth: 1000) - 22) < 0.001)
        #expect(Layout.minimumFontSize(imageWidth: 100) == 8)
    }

    // MARK: Language model

    @Test("Prompt contains context and numbered bubbles")
    func languageModelPrompt() {
        let prompt = Layout.languageModelPrompt(
            texts: ["I'M FINE.", "REALLY,\nI AM!"],
            context: [(source: "WHO ARE YOU?", target: "Wer bist du?")]
        )
        #expect(prompt == """
            Earlier lines of the same comic, for context only:
            WHO ARE YOU? => Wer bist du?

            Translate these speech bubbles:
            1: I'M FINE.
            2: REALLY, I AM!

            """)
        #expect(!Layout.languageModelPrompt(texts: ["HI"], context: []).contains("context"))
    }

    @Test("Instructions name the languages, with German specifics only for German")
    func languageModelInstructions() {
        let german = Layout.languageModelInstructions(source: "en", target: "de")
        let french = Layout.languageModelInstructions(source: "ja", target: "fr")
        #expect(german.contains("\"du\"") && german.contains("Example input"))
        #expect(!french.contains("\"du\"") && !french.contains("Example input"))
        #expect(french.contains(Layout.languageName("fr")) && french.contains(Layout.languageName("ja")))
        #expect(french.hasSuffix("Don't add notes or explanations."))
    }

    @Test("Blocks side by side are read right to left in manga")
    func readingOrder() {
        func block(_ text: String, x: CGFloat, y: CGFloat) -> Layout.Block {
            let line = Layout.Line(text: text, rect: CGRect(x: x, y: y, width: 50, height: 20))
            return Layout.Block(text: text, lines: [line], rect: line.rect, lineHeight: 20, isAllCaps: false)
        }
        let blocks = [block("left", x: 0, y: 5), block("right", x: 200, y: 0), block("below", x: 0, y: 100)]
        #expect(Layout.readingOrder(blocks, rightToLeft: true).map(\.text) == ["right", "left", "below"])
        #expect(Layout.readingOrder(blocks, rightToLeft: false).map(\.text) == ["left", "right", "below"])
    }

    @Test("Numbered model output is parsed in order")
    func parseNumberedLines() {
        let output = """
            Here you go:
            2. Wirklich, mir geht's gut!
            1: "Alles okay."
            [3] ...und dann?
            """
        #expect(Layout.parseNumberedLines(output, count: 3) == ["Alles okay.", "Wirklich, mir geht's gut!", "...und dann?"])
        #expect(Layout.parseNumberedLines("1) -- Nein!", count: 1) == ["-- Nein!"])
    }

    @Test("Missing translations are nil")
    func parseIncompleteOutput() {
        #expect(Layout.parseNumberedLines("1: Hallo", count: 2) == ["Hallo", nil])
        // an empty translation means it was translated with the text before it
        #expect(Layout.parseNumberedLines("1: Hallo du\n2:", count: 2) == ["Hallo du", ""])
        #expect(Layout.parseNumberedLines("5: Hallo", count: 2) == [nil, nil])
        #expect(Layout.parseNumberedLines("Ich kann dabei nicht helfen.", count: 1) == [nil])
        #expect(Layout.parseNumberedLines("", count: 0).isEmpty)
    }

    // MARK: Speech bubbles

    /// A 60×40 white window with a black elliptic outline around (30, 20) and black "letters" in the middle.
    private func bubbleWindow(outline: Bool = true) -> (width: Int, height: Int, isBackground: (Int) -> Bool) {
        let width = 60
        let height = 40
        var background = [Bool](repeating: true, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let distance = pow(Double(x - 30) / 25, 2) + pow(Double(y - 20) / 15, 2)
                if outline && abs(distance - 1) < 0.12 {
                    background[y * width + x] = false
                }
                if (18...42).contains(x) && (17...23).contains(y) && x % 3 == 0 {
                    background[y * width + x] = false
                }
            }
        }
        return (width, height, { background[$0] })
    }

    @Test("Bubble mask covers the bubble and its lettering, not the outline or outside")
    func bubbleMask() throws {
        let window = bubbleWindow()
        let mask = try #require(Layout.bubbleMask(
            width: window.width,
            height: window.height,
            textRect: CGRect(x: 18, y: 17, width: 25, height: 7),
            isBackground: window.isBackground
        ))
        #expect(mask[20 * 60 + 21]) // a letter
        #expect(mask[20 * 60 + 10]) // bubble background
        #expect(!mask[20 * 60 + 5]) // the outline
        #expect(!mask[0]) // outside
    }

    @Test("Text without an outline around it has no bubble, unless the page edge closes it")
    func noBubble() {
        let window = bubbleWindow(outline: false)
        let textRect = CGRect(x: 18, y: 17, width: 25, height: 7)
        #expect(Layout.bubbleMask(width: 60, height: 40, textRect: textRect, isBackground: window.isBackground) == nil)
        let closed = Layout.OpenEdges(top: false, left: false, bottom: false, right: false)
        #expect(Layout.bubbleMask(width: 60, height: 40, textRect: textRect, openEdges: closed, isBackground: window.isBackground) != nil)
    }

    @Test("Inscribed rect stays inside the bubble and uses most of it")
    func inscribedRect() throws {
        let window = bubbleWindow()
        let mask = try #require(Layout.bubbleMask(
            width: window.width,
            height: window.height,
            textRect: CGRect(x: 18, y: 17, width: 25, height: 7),
            isBackground: window.isBackground
        ))
        let rect = try #require(Layout.inscribedRect(in: mask, width: 60, height: 40, around: CGPoint(x: 26, y: 19)))
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) {
                #expect(mask[y * 60 + x])
            }
        }
        #expect(abs(rect.midX - 30) <= 1 && abs(rect.midY - 20) <= 1)
        #expect(rect.width >= 30 && rect.height >= 16)
    }

    @Test("Balanced width keeps the line count with the narrowest width")
    func balancedWidth() {
        // 100 wide text: one line up to 100, two lines from 50, otherwise three
        let height: (CGFloat) -> CGFloat = { width in width >= 100 ? 10 : width >= 50 ? 20 : 30 }
        #expect(abs(Layout.balancedWidth(minimum: 20, maximum: 80, height: height) - 50) <= 1)
        #expect(abs(Layout.balancedWidth(minimum: 20, maximum: 120, height: height) - 100) <= 1)
    }

    @Test("Dilation grows the mask by the radius")
    func dilate() {
        var mask = [Bool](repeating: false, count: 25)
        mask[12] = true
        let dilated = Layout.dilate(mask, width: 5, height: 5, radius: 1)
        #expect(dilated.filter { $0 }.count == 9)
        #expect(dilated[6] && dilated[18] && !dilated[0])
    }

    @Test("Inpainting interpolates masked pixels from their neighbors")
    func inpaint() {
        // a horizontal gradient from 0 to 200 with the middle column masked
        let width = 5
        let height = 3
        var colors = (0..<width * height).map { index -> (UInt8, UInt8, UInt8) in
            let value = UInt8(index % width * 50)
            return (value, value, value)
        }
        colors[7] = (255, 0, 0) // lettering
        var mask = [Bool](repeating: false, count: width * height)
        mask[7] = true
        Layout.inpaint(
            width: width,
            height: height,
            mask: mask,
            fallback: (9, 9, 9),
            color: { colors[$0] },
            setColor: { colors[$0] = $1 }
        )
        // the row gives 100, the column gives 100 (from the pixels above and below)
        #expect(colors[7] == (100, 100, 100))
        #expect(colors[6] == (50, 50, 50))

        // without usable neighbors, the fallback color is used
        colors[7] = (255, 0, 0)
        Layout.inpaint(
            width: width,
            height: height,
            mask: mask,
            fallback: (9, 9, 9),
            canSample: { _ in false },
            color: { colors[$0] },
            setColor: { colors[$0] = $1 }
        )
        #expect(colors[7] == (9, 9, 9))
    }

    // MARK: Lettering

    @Test("Border interpolation follows a vertical gradient")
    func borderInterpolation() {
        // rows from 0 to 200, with a black "letter" in the middle
        let width = 5
        let height = 5
        let estimate = Layout.borderInterpolation(width: width, height: height) { index in
            if index == 12 { return (0, 0, 0) }
            let value = UInt8(index / width * 50)
            return (value, value, value)
        }
        #expect(estimate[12] == (100, 100, 100))
        #expect(estimate[0] == (0, 0, 0))
    }

    @Test("Connected ink includes glyph parts outside the seed rect, but not other ink")
    func connectedInk() {
        // a 10×10 grid with a vertical stroke at x = 2 from y = 1 to 8 and a separate dot at (7, 7)
        let width = 10
        let ink = (0..<100).map { index in
            let x = index % width
            let y = index / width
            return (x == 2 && (1...8).contains(y)) || (x == 7 && y == 7)
        }
        let mask = Layout.connectedInk(
            width: width,
            height: 10,
            seedRect: CGRect(x: 0, y: 0, width: 5, height: 3),
            bound: nil,
            isInk: { ink[$0] }
        )
        #expect(mask[8 * width + 2])
        #expect(!mask[7 * width + 7])
        let bounded = Layout.connectedInk(
            width: width,
            height: 10,
            seedRect: CGRect(x: 0, y: 0, width: 5, height: 3),
            bound: (0..<100).map { $0 / width < 5 },
            isInk: { ink[$0] }
        )
        #expect(bounded[4 * width + 2] && !bounded[5 * width + 2])
    }

    @Test("Ink metrics measure size and stroke thickness")
    func inkMetrics() throws {
        // a 3 px thick, 20 px tall vertical bar
        let width = 10
        let mask = (0..<width * 24).map { index in
            (3...5).contains(index % width) && (2...21).contains(index / width)
        }
        let metrics = try #require(Layout.inkMetrics(mask, width: width, height: 24))
        #expect(metrics.width == 3)
        #expect(metrics.height == 20)
        // the outline is everything but the 1 px wide core, so the stroke comes out a bit thinner than 3 px
        #expect(abs(metrics.strokeRatio * 20 - 2.6) < 0.3)
        #expect(Layout.inkMetrics(mask, width: width, height: 24, in: CGRect(x: 0, y: 0, width: 3, height: 24)) == nil)
    }

    @Test("Ink color ignores anti-aliased edges, text color needs contrast")
    func inkAndTextColor() {
        let white: Layout.RGB = (255, 255, 255)
        let ink: [Layout.RGB] = [(200, 40, 40), (210, 50, 50), (190, 30, 30), (240, 200, 200), (230, 180, 180)]
        let color = Layout.inkColor(ink, background: white)
        #expect(color.map { [$0.0, $0.1, $0.2] } == [200, 40, 40])
        #expect(Layout.inkColor([], background: white) == nil)
        // the fill, not the highlights standing out more from the background, or the darker edges of blue lettering
        let cyan = Array(repeating: (0, 220, 230) as Layout.RGB, count: 5) + Array(repeating: (250, 250, 250), count: 4)
        #expect(Layout.inkColor(cyan, background: (0, 0, 0)).map { [$0.0, $0.1, $0.2] } == [0, 220, 230])
        let blue = Array(repeating: (40, 90, 210) as Layout.RGB, count: 5) + Array(repeating: (10, 20, 70), count: 4)
        #expect(Layout.inkColor(blue, background: white).map { [$0.0, $0.1, $0.2] } == [40, 90, 210])
        #expect(Layout.textColor(inkColor: (200, 40, 40), background: white) == (200, 40, 40))
        #expect(Layout.textColor(inkColor: (230, 230, 230), background: white) == (0, 0, 0))
        #expect(Layout.textColor(inkColor: nil, background: (20, 20, 20)) == (255, 255, 255))
    }

    @Test("Erasing lettering removes what the first pass left")
    func eraseLettering() {
        // a white 12×12 grid with a black bar at x = 4...5; the first pass only knows half of it
        let width = 12
        var pixels: [Layout.RGB] = (0..<144).map { (4...5).contains($0 % width) && (2...9).contains($0 / width) ? (0, 0, 0) : (255, 255, 255) }
        let isInk = { (index: Int) in pixels[index] != (255, 255, 255) }
        Layout.eraseLettering(
            ink: (0..<144).map { $0 % width == 4 && (2...9).contains($0 / width) },
            size: (width, 12),
            seedRect: CGRect(x: 2, y: 2, width: 6, height: 8),
            region: [Bool](repeating: true, count: 144),
            radius: 0,
            isInk: { isInk($0) && pixels[$0].0 < 128 },
            isFaint: isInk,
            erase: { mask in
                Layout.inpaint(
                    width: width,
                    height: 12,
                    mask: mask,
                    fallback: (255, 255, 255),
                    canSample: { pixels[$0].0 > 128 },
                    color: { pixels[$0] },
                    setColor: { pixels[$0] = $1 }
                )
            }
        )
        #expect(pixels.allSatisfy { $0.0 > 128 })
    }

    @Test("Slant tells upright from italic lettering")
    func slant() {
        // two 2 px wide bars, 20 px tall: upright, and leaning right by 1 px per 4 px of height
        let width = 30
        func mask(slant: Double) -> [Bool] {
            (0..<width * 20).map { index in
                let x = Double(index % width)
                let shift = slant * (10 - Double(index / width))
                return [8, 18].contains { abs(x - Double($0) - shift) < 1 }
            }
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: 20)
        #expect(Layout.slant(mask(slant: 0), width: width, height: 20, in: rect) == 0)
        #expect(abs(Layout.slant(mask(slant: 0.25), width: width, height: 20, in: rect) - 0.25) <= 0.05)
    }
}

// MARK: - Lettering and Recognition

extension PageTranslationLayoutTests {

    @Test("A band around the strokes is a glow if it's wide or an outline if black or white, anti-aliased edges are neither")
    func band() throws {
        let white: Layout.RGB = (255, 255, 255)
        let width = 30
        let height = 30
        // a vertical stroke 4 px wide, with a band on both sides
        func band(stroke: Layout.RGB, band: Int, bandColor: Layout.RGB, background: Layout.RGB = white) -> Layout.Band? {
            let colors = (0..<width * height).map { index -> Layout.RGB in
                let x = index % width
                guard (5...24).contains(index / width) else { return background }
                if (13...16).contains(x) {
                    return stroke
                }
                return (13 - band..<13).contains(x) || (17..<17 + band).contains(x) ? bandColor : background
            }
            let ink = colors.map { !Layout.isSimilar($0, background) }
            return Layout.band(ink, width: width, height: height, background: background) { colors[$0] }
        }
        let purple: Layout.RGB = (70, 20, 80)
        let glow = try #require(band(stroke: purple, band: 4, bandColor: (200, 150, 230)))
        #expect([glow.stroke.0, glow.stroke.1, glow.stroke.2] == [70, 20, 80])
        #expect([glow.color.0, glow.color.1, glow.color.2] == [200, 150, 230])
        #expect(abs(glow.width - 4) < 0.5)
        #expect(glow.isGlow)

        // white lettering with a black outline on a light background
        let outline = try #require(band(stroke: white, band: 1, bandColor: (10, 10, 10), background: (200, 180, 230)))
        #expect([outline.stroke.0, outline.color.0] == [255, 10])
        #expect(!outline.isGlow)

        // gray anti-aliasing 1 px wide, and one color
        #expect(band(stroke: purple, band: 1, bandColor: (160, 140, 165)) == nil)
        #expect(band(stroke: (0, 0, 0), band: 1, bandColor: (128, 128, 128)) == nil)
        #expect(band(stroke: purple, band: 0, bandColor: white) == nil)
    }

    @Test("A translation that includes the next blocks gets their area if they're close")
    func translationAreas() {
        let blocks = [
            Layout.Block(text: "COULD IT BE", lines: [], rect: CGRect(x: 0, y: 0, width: 100, height: 20), lineHeight: 20, isAllCaps: true),
            Layout.Block(text: "WISH TO HAVE", lines: [], rect: CGRect(x: 0, y: 30, width: 120, height: 30), lineHeight: 30, isAllCaps: true),
            Layout.Block(text: "A MEAL", lines: [], rect: CGRect(x: 0, y: 70, width: 60, height: 15), lineHeight: 15, isAllCaps: true),
            Layout.Block(text: "FAR", lines: [], rect: CGRect(x: 500, y: 500, width: 60, height: 15), lineHeight: 15, isAllCaps: true)
        ]
        let translations = ["Hättet Ihr gern eine Mahlzeit?", "", " ", ""]
        let areas = Layout.translationAreas(blocks: blocks, translations: translations)
        #expect(areas[0] == CGRect(x: 0, y: 0, width: 120, height: 85))
        #expect(areas[3] == blocks[3].rect)
        // translated together with the first block, or left out
        #expect(!Layout.isLeftOut(1, blocks: blocks, translations: translations, areas: areas))
        #expect(Layout.isLeftOut(3, blocks: blocks, translations: translations, areas: areas))
        #expect(!Layout.isLeftOut(0, blocks: blocks, translations: translations, areas: areas))

        // a large sound effect the model left out below a bubble isn't part of its translation
        let withEffect = [
            Layout.Block(text: "YES, MY LIEGE...!", lines: [], rect: CGRect(x: 269, y: 683, width: 372, height: 58), lineHeight: 40, isAllCaps: true),
            Layout.Block(text: "SPRING", lines: [], rect: CGRect(x: 102, y: 760, width: 432, height: 165), lineHeight: 150, isAllCaps: true)
        ]
        let effectTranslations = ["Ja, mein Gebieter...!", ""]
        let effectAreas = Layout.translationAreas(blocks: withEffect, translations: effectTranslations)
        #expect(effectAreas[0] == withEffect[0].rect)
        #expect(Layout.isLeftOut(1, blocks: withEffect, translations: effectTranslations, areas: effectAreas))
    }

    @Test("Speed lines read as text aren't lettering")
    func plausibleLines() {
        func line(_ text: String, width: CGFloat) -> Layout.Line {
            Layout.Line(text: text, rect: CGRect(x: 0, y: 0, width: width, height: 20))
        }
        #expect(Layout.isPlausible(line("I'M...", width: 70)))
        #expect(Layout.isPlausible(line("I'LL GO", width: 90)))
        #expect(!Layout.isPlausible(line("IIl1|I", width: 60)))
        #expect(!Layout.isPlausible(line("HE", width: 300)))
        #expect(Layout.isPlausible(line("I...", width: 40)))
        #expect(!Layout.isPlausible(line("l !", width: 30)))
        #expect(!Layout.isPlausible(line("/!", width: 20)))
        // a lone "I" can be a line of a narrow bubble, `keptLines` decides
        #expect(Layout.isPlausible(line("I", width: 10)))
    }

    @Test("Scanlation watermarks with web addresses aren't lettering")
    func webAddresses() {
        #expect(Layout.containsWebAddress("discord.gg/abc123"))
        #expect(Layout.containsWebAddress("READ AT WWW.MANGASITE.COM!"))
        #expect(Layout.containsWebAddress("https://example.xyz/series"))
        #expect(Layout.containsWebAddress("mangasite.net"))
        #expect(!Layout.containsWebAddress("WAIT... WHAT?!"))
        #expect(!Layout.containsWebAddress("I SAID NO.COME BACK!"))
        #expect(!Layout.containsWebAddress("U.S.A. OR...COM"))
        #expect(!Layout.isPlausible(Layout.Line(text: "READ AT MANGASITE.COM", rect: CGRect(x: 0, y: 0, width: 300, height: 20))))
    }

    @Test("Uncertain lines and lone letters are kept as lines of a bubble with certain ones, also through each other")
    func keptLines() {
        // a narrow bubble: "I" on its own line, then stylized lines with low confidence
        let bubble = [
            (line: line("I", 145, 100, 10), confidence: Float(1)),
            (line: line("REALLY", 120, 124, 60), confidence: 1),
            (line: line("HATE", 125, 148, 50), confidence: 0.3),
            (line: line("YOU!!", 125, 172, 50), confidence: 0.3)
        ]
        let kept = Layout.keptLines(bubble)
        #expect(Layout.blocks(from: kept).map(\.text) == ["I REALLY HATE YOU!!"])

        // the same uncertain lines and a stroke read as "I" on their own are noise
        let noise = [
            (line: line("I", 400, 300, 10, 120), confidence: Float(1)),
            (line: line("HATE", 125, 148, 50), confidence: 0.3),
            (line: line("YOU!!", 125, 172, 50), confidence: 0.3),
            (line: line("FAR AWAY", 400, 700, 80), confidence: 1)
        ]
        #expect(Layout.keptLines(noise).map(\.text) == ["FAR AWAY"])
    }

    @Test("Text regions merge the words and lines of a bubble, and stay apart from other bubbles")
    func textRegions() {
        let words = [
            CGRect(x: 100, y: 100, width: 60, height: 20),
            CGRect(x: 170, y: 100, width: 50, height: 20),
            CGRect(x: 110, y: 125, width: 90, height: 20),
            CGRect(x: 600, y: 700, width: 80, height: 20)
        ]
        let regions = Layout.textRegions(words, in: CGRect(x: 0, y: 0, width: 800, height: 725))
        #expect(regions.count == 2)
        #expect(regions.contains(CGRect(x: 80, y: 90, width: 160, height: 65)))
        #expect(regions.contains(CGRect(x: 580, y: 690, width: 120, height: 35)))
    }

    @Test("Tall strips are recognized in overlapping parts whose cores cover each line once")
    func recognitionParts() {
        let page = Layout.recognitionParts(imageSize: CGSize(width: 1000, height: 1500))
        #expect(page.count == 1)
        #expect(page.first?.rect == CGRect(x: 0, y: 0, width: 1000, height: 1500))

        let strip = Layout.recognitionParts(imageSize: CGSize(width: 800, height: 10_000))
        #expect(strip.count == 9)
        #expect(strip.first?.core.lowerBound == 0 && strip.last?.core.upperBound == 10_000)
        for (part, next) in zip(strip, strip.dropFirst()) {
            #expect(part.core.upperBound == next.core.lowerBound)
            #expect(part.rect.maxY - next.rect.minY >= 400)
        }
        for part in strip {
            #expect(part.rect.height <= 1600 && part.rect.minY >= 0 && part.rect.maxY <= 10_000)
            #expect(part.rect.minY <= part.core.lowerBound - 200 || part.rect.minY == 0)
            #expect(part.rect.maxY >= part.core.upperBound + 200 || part.rect.maxY == 10_000)
            #expect(part.rect == part.rect.integral)
        }
    }

    @Test("The chapter language is recognized as Vision names it, or not at all")
    func recognitionLanguage() {
        let supported = ["en-US", "fr-FR", "pt-BR", "zh-Hans", "zh-Hant", "ja-JP"].map { Locale.Language(identifier: $0) }
        func language(_ code: String) -> Locale.Language? {
            Layout.recognitionLanguage(for: Locale.Language(identifier: code), supported: supported)
        }
        #expect(language("en") == supported[0])
        #expect(language("pt") == supported[2])
        #expect(language("zh-TW") == supported[4])
        #expect(language("zh") == supported[3])
        #expect(language("id") == nil)
    }

    @Test("Blocks move from an image stitched with its neighbors to the page")
    func offsetBlock() {
        let line = Layout.Line(text: "HI", rect: CGRect(x: 100, y: 50, width: 200, height: 40))
        let block = Layout.Block(text: "HI", lines: [line], rect: line.rect, lineHeight: 40, isAllCaps: true)
        let moved = block.offsetBy(dy: -400)
        #expect(moved.rect == CGRect(x: 100, y: -350, width: 200, height: 40))
        #expect(moved.lines.first?.rect == moved.rect)
        #expect(moved.lineHeight == 40)
    }

    @Test("Border interpolation leaves out a page edge that cuts the lettering, and averages along the border")
    func borderInterpolationCutEdge() {
        // gray 100 with black letter parts on the top row (the cut edge) and noise on the bottom row
        let width = 9
        let height = 5
        let interior = (0..<width * height).map { $0 / width == 0 || $0 % width > 0 && $0 % width < width - 1 && $0 / width < height - 1 }
        let estimate = Layout.borderInterpolation(width: width, height: height, interior: interior) { index in
            let x = index % width
            let y = index / width
            if y == 0 && x % 2 == 0 { return (0, 0, 0) }
            if y == height - 1 { return x % 2 == 0 ? (90, 90, 90) : (110, 110, 110) }
            return (100, 100, 100)
        }
        for index in interior.indices where interior[index] {
            #expect(abs(Int(estimate[index].0) - 100) <= 4)
        }
    }

    @Test("Lines in two colors change color between two lines, shaded lines don't")
    func colorChange() {
        let black: Layout.RGB = (10, 10, 10)
        let blue: Layout.RGB = (40, 90, 150)
        let gray: Layout.RGB = (25, 50, 80)
        #expect(Layout.colorChange(lineColors: [black, black, blue]) == CGFloat(2) / 3)
        #expect(Layout.colorChange(lineColors: [black, blue, blue, blue]) == 0.25)
        #expect(Layout.colorChange(lineColors: [black, gray, blue]) == nil)
        #expect(Layout.colorChange(lineColors: [black, blue, black]) == nil)
        #expect(Layout.colorChange(lineColors: [blue, blue]) == nil)
    }

    // MARK: Bubble outlines

    /// A 60×40 white window with a 2 px thick rectangular outline around (10, 8)...(49, 31), a gap of `gap` px in its top side,
    /// and lettering of 1 px wide strokes 2 px apart in the middle.
    private func gappedBubble(gap: Int) -> (Int) -> Bool {
        let width = 60
        let background = (0..<width * 40).map { index in
            let x = index % width
            let y = index / width
            let isOutline = (8...51).contains(x) && (6...33).contains(y) && !((10...49).contains(x) && (8...31).contains(y))
            let isGap = y < 8 && (30..<30 + gap).contains(x)
            let isLetter = (20...40).contains(x) && (17...23).contains(y) && x % 3 == 0
            return !(isOutline && !isGap) && !isLetter
        }
        return { background[$0] }
    }

    @Test("Small gaps in a bubble's outline are closed, open bubbles still have none")
    func bubbleMaskGaps() throws {
        let textRect = CGRect(x: 20, y: 17, width: 21, height: 7)
        let mask = try #require(Layout.bubbleMask(width: 60, height: 40, textRect: textRect, isBackground: gappedBubble(gap: 2)))
        #expect(mask[20 * 60 + 21] && mask[9 * 60 + 11] && mask[31 * 60 + 49]) // a letter, the corners inside
        #expect(!mask[7 * 60 + 30] && !mask[3 * 60 + 30] && !mask[0]) // the gap and outside
        // without closing gaps, the fill leaks out through it
        #expect(Layout.bubbleMask(width: 60, height: 40, textRect: textRect, gapRadius: 0, isBackground: gappedBubble(gap: 2)) == nil)
        #expect(Layout.bubbleMask(width: 60, height: 40, textRect: textRect, isBackground: gappedBubble(gap: 8)) == nil)
        // the fill still passes between letters closer than the gaps it closes
        let wide = try #require(Layout.bubbleMask(width: 60, height: 40, textRect: textRect, gapRadius: 2, isBackground: gappedBubble(gap: 4)))
        #expect(wide[20 * 60 + 21] && wide[12 * 60 + 15] && !wide[3 * 60 + 31])
    }

    @Test("Inpainting a small mask in a large grid matches the neighbors in its rows and columns")
    func inpaintSmallMask() {
        // a vertical gradient with two masked pixels far apart
        let width = 40
        var colors = (0..<width * 30).map { index -> Layout.RGB in
            let value = UInt8(index / width * 5)
            return (value, value, value)
        }
        let masked = [5 * width + 3, 22 * width + 31]
        for index in masked {
            colors[index] = (255, 0, 0)
        }
        Layout.inpaint(
            width: width,
            height: 30,
            mask: colors.indices.map { masked.contains($0) },
            fallback: (9, 9, 9),
            color: { colors[$0] },
            setColor: { colors[$0] = $1 }
        )
        #expect(colors[masked[0]] == (25, 25, 25))
        #expect(colors[masked[1]] == (110, 110, 110))
    }
}

// MARK: - Recognition

extension PageTranslationLayoutTests {

    @Test("A line is split where its words aren't on one line, like a larger sound effect above a bubble's first line")
    func splitLine() {
        func word(_ text: String, _ rect: CGRect) -> Layout.Line {
            Layout.Line(text: text, rect: rect)
        }
        let words = [
            word("PFFT", CGRect(x: 405, y: 415, width: 140, height: 60)),
            word("OH,", CGRect(x: 478, y: 515, width: 60, height: 30)),
            word("YOUR", CGRect(x: 548, y: 516, width: 100, height: 30)),
            word("MAJESTY!", CGRect(x: 658, y: 514, width: 150, height: 31))
        ]
        #expect(Layout.splitLine(words: words) == [
            words[0],
            word("OH, YOUR MAJESTY!", CGRect(x: 478, y: 514, width: 330, height: 32))
        ])
        // italic or uneven lettering stays one line
        let slanted = [word("YES,", CGRect(x: 0, y: 0, width: 60, height: 30)), word("MY", CGRect(x: 70, y: 6, width: 40, height: 28))]
        #expect(Layout.splitLine(words: slanted).count == 1)
    }
}
