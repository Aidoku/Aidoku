import SwiftUI

struct ScanlatorsView: View {
    let scanlators: [String]
    @Binding var preferences: ScanlatorPreferences

    private struct Row: Hashable {
        let scanlator: String
        let isMovable: Bool
    }

    private var rows: [Row] {
        preferences.sorted(scanlators).map { .init(scanlator: $0, isMovable: preferences.deduplicatesChapters) }
    }

    var body: some View {
        List {
            Section {
                Toggle(NSLocalizedString("DEDUPLICATE_CHAPTERS"), isOn: $preferences.deduplicatesChapters)
            }
            Section {
                ForEach(rows, id: \.self) { row in
                    view(for: row.scanlator)
                        .moveDisabled(!row.isMovable)
                }
                .onMove { offsets, destination in
                    var order = rows.map(\.scanlator)
                    order.move(fromOffsets: offsets, toOffset: destination)
                    preferences.order = order
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, Binding.constant(.active))
        .animation(.default, value: preferences)
        .navigationTitle(NSLocalizedString("SCANLATORS"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func view(for scanlator: String) -> some View {
        let ignored = preferences.ignored.contains(scanlator)
        return HStack {
            Text(scanlator.isEmpty ? NSLocalizedString("NO_SCANLATOR") : scanlator)
                .foregroundStyle(ignored ? .secondary : .primary)
            Spacer()
            Button {
                if ignored {
                    preferences.ignored.removeAll { $0 == scanlator }
                } else {
                    preferences.ignored.append(scanlator)
                }
            } label: {
                Image(systemName: ignored ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .accessibilityLabel(NSLocalizedString("IGNORE"))
            .accessibilityAddTraits(ignored ? .isSelected : [])
        }
    }
}
