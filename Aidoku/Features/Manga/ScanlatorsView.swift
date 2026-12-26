import SwiftUI

struct ScanlatorsView: View {
    let scanlators: [String]
    @Binding var preferences: ScanlatorPreferences
    var canAdd = false

    private struct Row: Hashable {
        let scanlator: String
        let isMovable: Bool
        let isDeletable: Bool
    }

    private var rows: [Row] {
        let added = canAdd ? preferences.savedScanlators.filter { !scanlators.contains($0) } : []
        return preferences.sorted(scanlators + added).map {
            .init(
                scanlator: $0,
                isMovable: preferences.deduplicatesChapters,
                isDeletable: added.contains($0)
            )
        }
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
                        .deleteDisabled(!row.isDeletable)
                }
                .onDelete { offsets in
                    let removed = offsets.map { rows[$0].scanlator }
                    removed.forEach { preferences.remove($0) }
                }
                .onMove { offsets, destination in
                    var order = rows.map(\.scanlator)
                    order.move(fromOffsets: offsets, toOffset: destination)
                    preferences.order = order
                }
                if canAdd {
                    Button {
                        showAddPrompt()
                    } label: {
                        Label(NSLocalizedString("SCANLATOR_ADD"), systemImage: "plus")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, Binding.constant(.active))
        .animation(.default, value: preferences)
        .navigationTitle(NSLocalizedString("SCANLATORS"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func showAddPrompt() {
        var alertTextField: UITextField?
        UIApplication.shared.appDelegate?.presentAlert(
            title: NSLocalizedString("SCANLATOR_ADD"),
            message: NSLocalizedString("SCANLATOR_ADD_TEXT"),
            actions: [
                UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel),
                UIAlertAction(title: NSLocalizedString("ADD"), style: .default) { _ in
                    add(alertTextField?.text ?? "")
                }
            ],
            textFieldHandlers: [
                { textField in
                    textField.placeholder = NSLocalizedString("SCANLATOR")
                    textField.autocapitalizationType = .words
                    textField.autocorrectionType = .no
                    textField.returnKeyType = .done
                    alertTextField = textField
                }
            ],
            textFieldDisablesLastActionWhenEmpty: true
        )
    }

    private func add(_ name: String) {
        let scanlator = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !scanlator.isEmpty, !rows.contains(where: { $0.scanlator == scanlator }) else { return }
        preferences.order.append(scanlator)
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
