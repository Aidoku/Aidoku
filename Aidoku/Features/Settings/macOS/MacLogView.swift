//
//  MacLogView.swift
//  Aidoku (macOS)
//
//  SwiftUI log viewer replacing the UIKit LogViewController on macOS: the stored log
//  plus live entries, monospaced and selectable, with clear / copy actions.
//

#if os(macOS)
import SwiftUI

struct MacLogView: View {
    @State private var entries: [LogEntry] = []

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if entries.isEmpty {
                        Text("Log is empty")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(entries.indices, id: \.self) { index in
                        line(entries[index])
                            .id(index)
                    }
                }
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .onChange(of: entries.count) { _, count in
                proxy.scrollTo(count - 1, anchor: .bottom)
            }
        }
        .navigationTitle(NSLocalizedString("DISPLAY_LOGS"))
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(NSLocalizedString("COPY"), systemImage: "doc.on.doc") {
                    let text = entries.map { prefix(for: $0.type) + $0.message }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                Button(NSLocalizedString("CLEAR"), systemImage: "trash") {
                    entries = []
                    Task { await LogManager.logger.store.clear() }
                }
            }
        }
        .task {
            entries = await LogManager.logger.store.entries
            let stream = await LogManager.logger.store.logStream()
            for await entry in stream {
                entries.append(entry)
            }
        }
    }

    private func line(_ entry: LogEntry) -> some View {
        (Text(prefix(for: entry.type)).foregroundColor(color(for: entry.type)) + Text(entry.message))
    }

    private func prefix(for type: LogType) -> String {
        switch type {
            case .default: ""
            case .info: "[INFO] "
            case .debug: "[DEBUG] "
            case .warning: "[WARN] "
            case .error: "[ERROR] "
        }
    }

    private func color(for type: LogType) -> Color {
        switch type {
            case .info: .blue
            case .warning: .yellow
            case .error: .red
            default: .primary
        }
    }
}
#endif
