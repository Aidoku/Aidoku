//
//  MacSnapshotHarness.swift
//  Aidoku (macOS)
//
//  DEBUG-only layout check. Launch with:
//    Aidoku.app/Contents/MacOS/Aidoku -snapshotDir /path/to/out [-snapshotSection library]
//  The app resizes its own window to a landscape-like and a portrait-like size,
//  renders each to PNG (no Screen Recording permission needed), then quits.
//

#if DEBUG && os(macOS)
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

    static func runIfRequested(appDelegate: AppDelegate) {
        guard let directory = outputDirectory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if let section = requestedSection {
                appDelegate.requestedSection = section
            }
            try? await Task.sleep(for: .seconds(2))
            // Render into a dedicated utility panel: tiling window managers (e.g. AeroSpace)
            // pin standard windows to tile sizes but leave panels floating and resizable.
            let panel = NSPanel(
                contentRect: NSRect(origin: .zero, size: sizes[0].size),
                styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView, .utilityWindow],
                backing: .buffered,
                defer: false
            )
            panel.isFloatingPanel = false
            panel.isReleasedWhenClosed = false
            panel.title = "Aidoku"
            panel.contentViewController = NSHostingController(
                rootView: MacRootView()
                    .environmentObject(appDelegate)
                    .tint(.pink)
            )
            panel.orderFrontRegardless()
            for (name, size) in sizes {
                panel.setContentSize(size)
                panel.center()
                try? await Task.sleep(for: .seconds(1.5))
                let actual = panel.contentLayoutRect.size
                let url = directory.appendingPathComponent("\(name).png")
                if capture(window: panel, to: url) {
                    print("snapshot: \(name) requested \(Int(size.width))x\(Int(size.height)) actual \(Int(actual.width))x\(Int(actual.height)) -> \(url.path)")
                } else {
                    FileHandle.standardError.write(Data("snapshot: failed \(name)\n".utf8))
                }
            }
            panel.close()
            NSApp.terminate(nil)
        }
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
