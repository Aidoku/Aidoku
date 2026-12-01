import Foundation
import Testing
@testable import Aidoku

@Suite struct BackupSaveTests {
    @Test func saveAndRename() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let backup = Backup(date: .now, name: "original")
        try await BackupManager.shared.save(backup: backup, url: url)
        #expect(Backup.load(from: url)?.name == "original")
        let renamed = try await BackupManager.shared.renameBackup(url: url, name: "renamed")
        #expect(renamed)
        #expect(Backup.load(from: url)?.name == "renamed")
    }

    @Test func writeToMissingDirectoryFails() async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("backup.aib")
        await #expect(throws: (any Error).self) {
            try await BackupManager.shared.save(backup: Backup(date: .now), url: url)
        }
    }
}
