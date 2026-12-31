//
//  MacSnapshotHarness.swift
//  Aidoku (macOS)
//
//  DEBUG-only layout check. Launch with:
//    Aidoku.app/Contents/MacOS/Aidoku -snapshotDir /path/to/out [-snapshotSection library]
//    Aidoku.app/Contents/MacOS/Aidoku -snapshotDir /path/to/out -snapshotReader
//    Aidoku.app/Contents/MacOS/Aidoku -snapshotDir /path/to/out -snapshotManga
//  The app resizes its own window to landscape-like and portrait-like sizes,
//  renders each to PNG (no Screen Recording permission needed), then quits.
//  -snapshotReader renders the reader with generated pages (no source, no history
//  writes) in paged (rtl) and strip (webtoon) modes.
//

#if DEBUG && os(macOS)
import AidokuRunner
import AppKit
import SwiftUI

@MainActor
enum MacSnapshotHarness {
    static let sizes: [(name: String, size: NSSize)] = [
        ("landscape", NSSize(width: 1280, height: 800)),
        ("portrait", NSSize(width: 520, height: 900)),
        ("narrow", NSSize(width: 480, height: 640))
    ]

    static var outputDirectory: URL? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-snapshotDir"), index + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[index + 1], isDirectory: true)
    }

    static var requestedSection: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-snapshotSection"), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    static var readerRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-snapshotReader")
    }

    static func runIfRequested(appDelegate: AppDelegate) {
        guard let directory = outputDirectory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if readerRequested {
                await snapshotReader(appDelegate: appDelegate, directory: directory)
            } else if ProcessInfo.processInfo.arguments.contains("-snapshotManga") {
                await snapshotManga(appDelegate: appDelegate, directory: directory)
            } else {
                var shots: [(name: String, size: NSSize, before: (@MainActor () -> Void)?)] = sizes.map { ($0.name, $0.size, nil) }
                if let point = clickPoint {
                    // also capture after clicking a point (top-left window coordinates, landscape size)
                    shots.append(("landscape-clicked", sizes[0].size, { click(at: point) }))
                }
                await render(
                    MacRootView(initialSection: requestedSection.flatMap(MacSection.init(rawValue:)))
                        .environmentObject(appDelegate)
                        .tint(.pink),
                    shots: shots,
                    directory: directory
                )
            }
            NSApp.terminate(nil)
        }
    }

    private static func snapshotReader(appDelegate: AppDelegate, directory: URL) async {
        let pagesDirectory = directory.appendingPathComponent("pages", isDirectory: true)
        try? FileManager.default.createDirectory(at: pagesDirectory, withIntermediateDirectories: true)
        var pages: [Page] = []
        for index in 0..<8 {
            // page 5 is a wide two-page spread scan
            let size = index == 4 ? NSSize(width: 1600, height: 1150) : NSSize(width: 800, height: 1150)
            let url = pagesDirectory.appendingPathComponent("\(index + 1).png")
            writeTestPage(number: index + 1, size: size, to: url)
            pages.append(Page(sourceId: "snapshot", chapterId: "snapshot-2", index: index, imageURL: url.absoluteString))
        }
        MacReaderModel.debugPages = pages
        MacReaderModel.debugDisablesHistory = true

        let chapters = [
            AidokuRunner.Chapter(key: "snapshot-3", chapterNumber: 3),
            AidokuRunner.Chapter(key: "snapshot-2", chapterNumber: 2),
            AidokuRunner.Chapter(key: "snapshot-1", chapterNumber: 1)
        ]
        let manga = AidokuRunner.Manga(sourceKey: "snapshot", key: "snapshot", title: "Snapshot Series", chapters: chapters)

        let landscape = NSSize(width: 1280, height: 800)
        let portrait = NSSize(width: 560, height: 900)
        let narrow = NSSize(width: 380, height: 640)

        MacReaderModel.debugReadingMode = .rtl
        await render(
            MacReaderView(source: nil, manga: manga, chapter: chapters[1], startPage: 2, onClose: {})
                .environmentObject(appDelegate)
                .tint(.pink),
            shots: [
                ("reader-paged-landscape", landscape, nil),
                ("reader-paged-portrait", portrait, nil),
                ("reader-paged-narrow", narrow, nil),
                // turn to the wide page: it must be shown alone, not paired
                ("reader-paged-wide-landscape", landscape, { postKey(.leftArrow) })
            ],
            directory: directory
        )

        MacReaderModel.debugReadingMode = .webtoon
        await render(
            MacReaderView(source: nil, manga: manga, chapter: chapters[1], startPage: 1, onClose: {})
                .environmentObject(appDelegate)
                .tint(.pink),
            shots: [
                ("reader-strip-landscape", landscape, nil),
                ("reader-strip-portrait", portrait, nil),
                ("reader-strip-narrow", narrow, nil)
            ],
            directory: directory
        )

        // the real entry point: openReader must open a separate reader window
        let before = Set(NSApp.windows.map(\.windowNumber))
        appDelegate.openReader(source: nil, manga: manga, chapter: chapters[1])
        try? await Task.sleep(for: .seconds(2))
        let opened = NSApp.windows.filter { !before.contains($0.windowNumber) && $0.isVisible }
        print("snapshot: reader windows opened: \(opened.map(\.title)) sessions: \(appDelegate.readerSessions.count)")
        opened.forEach { $0.performClose(nil) }
        try? await Task.sleep(for: .seconds(1))
        print("snapshot: reader sessions after close: \(appDelegate.readerSessions.count)")
    }

    /// Manga detail with a canned series (no source, so nothing is fetched).
    private static func snapshotManga(appDelegate: AppDelegate, directory: URL) async {
        var chapters: [AidokuRunner.Chapter] = []
        for number in stride(from: 12, through: 1, by: -1) {
            let title: String? = number % 3 == 0 ? "A Longer Chapter Title That Needs Truncating In Narrow Windows" : nil
            let uploaded = Date(timeIntervalSince1970: 1_760_000_000 + Double(number) * 86_400)
            chapters.append(AidokuRunner.Chapter(
                key: "snapshot-\(number)",
                title: title,
                chapterNumber: Float(number),
                volumeNumber: Float((number - 1) / 4 + 1),
                dateUploaded: uploaded,
                scanlators: ["Snapshot Scans"]
            ))
        }
        let manga = AidokuRunner.Manga(
            sourceKey: "snapshot",
            key: "snapshot",
            title: "Snapshot Series With A Fairly Long Title",
            authors: ["Author Name"],
            description: String(repeating: "A description long enough to wrap over several lines and exercise the expandable text view. ", count: 4),
            tags: ["Action", "Adventure", "Comedy", "Drama", "Fantasy", "Slice of Life"],
            status: .ongoing,
            chapters: chapters
        )
        let coordinator = NavigationCoordinator(rootViewController: nil)
        await render(
            CoordinatedNavigationStack(coordinator: coordinator) {
                MangaView(source: nil, manga: manga, path: coordinator)
            }
            .environmentObject(appDelegate)
            .tint(.pink),
            shots: sizes.map { ("manga-\($0.name)", $0.size, nil) },
            directory: directory
        )
    }

    /// `-snapshotClick x,y`: a point in top-left window coordinates to click before an extra shot.
    static var clickPoint: NSPoint? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-snapshotClick"), index + 1 < args.count else { return nil }
        let parts = args[index + 1].split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return NSPoint(x: parts[0], y: parts[1])
    }

    /// Synthesizes a left click in the harness panel.
    private static func click(at point: NSPoint) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0 is NSPanel }) else { return }
        let location = NSPoint(x: point.x, y: window.frame.height - point.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type,
                location: location,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            ) {
                window.sendEvent(event)
            }
        }
    }

    /// Sends a key down to the key window (drives the reader's onKeyPress handler).
    private static func postKey(_ key: KeyEquivalent) {
        let characters: String = switch key {
            case .leftArrow: String(UnicodeScalar(NSLeftArrowFunctionKey)!)
            case .rightArrow: String(UnicodeScalar(NSRightArrowFunctionKey)!)
            default: String(key.character)
        }
        let keyCode: UInt16 = switch key {
            case .leftArrow: 123
            case .rightArrow: 124
            default: 0
        }
        guard
            let window = NSApp.windows.first(where: { $0.isVisible && $0 is NSPanel }),
            let event = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: keyCode
            )
        else { return }
        window.sendEvent(event)
    }

    private static func writeTestPage(number: Int, size: NSSize, to url: URL) {
        let image = NSImage(size: size, flipped: false) { rect in
            let hue = CGFloat(number % 8) / 8
            NSColor(calibratedHue: hue, saturation: 0.35, brightness: 0.95, alpha: 1).setFill()
            rect.fill()
            NSColor.black.setStroke()
            let border = NSBezierPath(rect: rect.insetBy(dx: 20, dy: 20))
            border.lineWidth = 8
            border.stroke()
            let text = "\(number)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: 360),
                .foregroundColor: NSColor.black
            ]
            let textSize = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: rect.midX - textSize.width / 2, y: rect.midY - textSize.height / 2), withAttributes: attributes)
            return true
        }
        guard
            let tiff = image.tiffRepresentation,
            let rep = NSBitmapImageRep(data: tiff),
            let data = rep.representation(using: .png, properties: [:])
        else { return }
        try? data.write(to: url)
    }

    /// Hosts `view` in a dedicated utility panel and captures it at each size. Tiling window
    /// managers (e.g. AeroSpace) pin standard windows to tile sizes but leave panels resizable.
    private static func render(
        _ view: some View,
        shots: [(name: String, size: NSSize, before: (@MainActor () -> Void)?)],
        directory: URL
    ) async {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: shots[0].size),
            styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = false
        panel.isReleasedWhenClosed = false
        panel.title = "Aidoku"
        panel.contentViewController = NSHostingController(rootView: view)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        for (name, size, before) in shots {
            panel.setContentSize(size)
            panel.center()
            try? await Task.sleep(for: .seconds(1.5))
            if let before {
                before()
                try? await Task.sleep(for: .seconds(1))
            }
            if let sheet = panel.attachedSheet {
                print("snapshot: \(name) has attached sheet \(type(of: sheet)) \(Int(sheet.frame.width))x\(Int(sheet.frame.height))")
            }
            let actual = panel.contentLayoutRect.size
            let url = directory.appendingPathComponent("\(name).png")
            if capture(window: panel, to: url) {
                print("snapshot: \(name) requested \(Int(size.width))x\(Int(size.height)) actual \(Int(actual.width))x\(Int(actual.height)) -> \(url.path)")
            } else {
                FileHandle.standardError.write(Data("snapshot: failed \(name)\n".utf8))
            }
        }
        panel.close()
    }

    private static func capture(window: NSWindow, to url: URL) -> Bool {
        // render the frame view so the titlebar/toolbar are included
        guard let view = window.contentView?.superview ?? window.contentView else { return false }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return false }
        view.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }
}
#endif
