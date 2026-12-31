//
//  ShareSheet+macOS.swift
//  Aidoku (macOS)
//
//  macOS replacement for UIActivityViewController-based share sheets.
//

#if os(macOS)
import AppKit
import UniformTypeIdentifiers

@MainActor
enum PlatformShare {
    /// Shows the system share picker anchored near the top-trailing corner of the key window.
    static func share(items: [Any]) {
        guard let contentView = (NSApp.keyWindow ?? NSApp.mainWindow)?.contentView else { return }
        let picker = NSSharingServicePicker(items: items)
        let anchor = NSRect(x: contentView.bounds.maxX - 40, y: contentView.bounds.maxY - 10, width: 1, height: 1)
        picker.show(relativeTo: anchor, of: contentView, preferredEdge: .minY)
    }

    /// macOS stand-in for "Save to Photos": asks where to save the image as PNG.
    static func save(image: NSImage, suggestedName: String?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = (suggestedName?.isEmpty == false ? suggestedName! : "Image") + ".png"
        guard panel.runModal() == .OK, let url = panel.url, let data = image.pngData() else { return }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            LogManager.logger.error("Failed to save image: \(error)")
        }
    }
}
#endif
