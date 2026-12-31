//
//  SwiftUIWrappers+macOS.swift
//  Aidoku (macOS)
//
//  macOS stand-ins for the iOS UIViewControllerRepresentable wrappers (SafariView,
//  DocumentPickerView) with the same initializers. Shared code presents them in a
//  sheet; on macOS they hand off to the system (default browser / NSOpenPanel) and
//  dismiss themselves, so no empty sheet lingers.
//

#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Opens the URL in the default browser (macOS has no in-app Safari view controller).
struct SafariView: View {
    @Binding var url: URL?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .task {
                if let url, url.scheme == "http" || url.scheme == "https" {
                    NSWorkspace.shared.open(url)
                }
                dismiss()
            }
    }
}

/// Runs an NSOpenPanel for the given content types, then dismisses.
public struct DocumentPickerView: View {
    public var allowedContentTypes: [UTType]
    public var allowsMultipleSelection: Bool = false
    public var onDocumentsPicked: ([URL]) -> Void

    @Environment(\.dismiss) private var dismiss

    public init(
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool = false,
        onDocumentsPicked: @escaping ([URL]) -> Void
    ) {
        self.allowedContentTypes = allowedContentTypes
        self.allowsMultipleSelection = allowsMultipleSelection
        self.onDocumentsPicked = onDocumentsPicked
    }

    public var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .task {
                // let the sheet finish presenting before the panel takes over
                try? await Task.sleep(for: .milliseconds(150))
                let panel = NSOpenPanel()
                panel.allowedContentTypes = allowedContentTypes
                panel.allowsMultipleSelection = allowsMultipleSelection
                panel.canChooseDirectories = false
                let response = panel.runModal()
                let urls = response == .OK ? panel.urls : []
                dismiss()
                if !urls.isEmpty {
                    onDocumentsPicked(urls)
                }
            }
    }
}
#endif
