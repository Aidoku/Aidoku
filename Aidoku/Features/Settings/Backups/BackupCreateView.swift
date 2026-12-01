//
//  BackupCreateView.swift
//  Aidoku
//
//  Created by Skitty on 9/28/25.
//

import SwiftUI

struct BackupCreateView: View {
    @State private var name = ""
    @State private var isSaving = false
    @State private var saveError = ""
    @State private var showSaveError = false
    @State private var libraryEntries = true
    @State private var chapters = true
    @State private var tracking = true
    @State private var history = true
    @State private var readingSessions = true
    @State private var vocabulary = false
    @State private var updates = false
    @State private var categories = true
    @State private var settings = true
    @State private var sourceLists = true
    @State private var sensitiveSettings = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatformNavigationStack {
            List {
                Section {
                    TextField(NSLocalizedString("BACKUP_NAME"), text: $name)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                } header: {
                    Text(NSLocalizedString("BACKUP_NAME"))
                }
                Section {
                    Toggle(NSLocalizedString("LIBRARY_ENTRIES"), isOn: $libraryEntries)
                    Toggle(NSLocalizedString("CHAPTERS"), isOn: $chapters)
                    Toggle(NSLocalizedString("TRACKING"), isOn: $tracking)
                    Toggle(NSLocalizedString("HISTORY"), isOn: $history)
                    Toggle(NSLocalizedString("CATEGORIES"), isOn: $categories)
                    Toggle(NSLocalizedString("READING_SESSIONS"), isOn: $readingSessions)
                    Toggle(NSLocalizedString("VOCABULARY"), isOn: $vocabulary)
                    Toggle(NSLocalizedString("MANGA_UPDATES"), isOn: $updates)
                } header: {
                    Text(NSLocalizedString("LIBRARY"))
                }
                Section {
                    Toggle(NSLocalizedString("SETTINGS"), isOn: $settings)
                    Toggle(NSLocalizedString("SOURCE_LISTS"), isOn: $sourceLists)
                    Toggle(NSLocalizedString("SENSITIVE_SETTINGS"), isOn: $sensitiveSettings)
                } header: {
                    Text(NSLocalizedString("SETTINGS"))
                }
            }
            .disabled(isSaving)
            .navigationTitle(NSLocalizedString("CREATE_BACKUP"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton {
                        dismiss()
                    }
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        DoneButton {
                            Task { await saveBackup() }
                        }
                    }
                }
            }
            .interactiveDismissDisabled(isSaving)
            .alert(NSLocalizedString("BACKUP_SAVE_ERROR"), isPresented: $showSaveError) {
                Button(NSLocalizedString("OK"), role: .cancel) {}
            } message: {
                Text(saveError)
            }
        }
    }

    private func saveBackup() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }

        do {
            try await BackupManager.shared.saveNewBackup(
                name: name,
                options: .init(
                    libraryEntries: libraryEntries,
                    history: history,
                    chapters: chapters,
                    tracking: tracking,
                    readingSessions: readingSessions,
                    vocabulary: vocabulary,
                    updates: updates,
                    categories: categories,
                    settings: settings,
                    sourceLists: sourceLists,
                    sensitiveSettings: sensitiveSettings
                )
            )
            dismiss()
        } catch {
            saveError = error.localizedDescription
            showSaveError = true
        }
    }
}
