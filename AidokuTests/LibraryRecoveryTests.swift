@testable import Aidoku
import CoreData
import Testing

@MainActor
struct LibraryRecoveryTests {
    private func makeContainer(in directory: URL) -> NSPersistentContainer {
        let model = CoreDataManager.shared.container.managedObjectModel
        let container = NSPersistentCloudKitContainer(name: "Aidoku", managedObjectModel: model)
        container.persistentStoreDescriptions = ["Cloud", "Local"].map { name in
            let url = directory.appendingPathComponent(name == "Cloud" ? "Aidoku.sqlite" : "Local.sqlite")
            let description = NSPersistentStoreDescription(url: url)
            description.configuration = name
            description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            return description
        }
        return container
    }

    @Test func missingLibraryStoreIsNotAnEmptyLibrary() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = makeContainer(in: directory)
        let coordinator = container.persistentStoreCoordinator
        let descriptions = container.persistentStoreDescriptions
        container.persistentStoreDescriptions = [descriptions[1]]
        container.loadPersistentStores { _, error in
            #expect(error == nil)
        }
        container.persistentStoreDescriptions = descriptions
        let local = try #require(coordinator.persistentStores.first)
        let model = LibraryViewModel(container: container)
        await model.loadLibrary()
        #expect(model.loadFailed)
        #expect(CoreDataManager.recoverLibraryStore(in: container))
        #expect(coordinator.persistentStores.contains { $0 === local })
        #expect(container.persistentStoreDescriptions.count == 2)
        #expect(!CoreDataManager.recoverLibraryStore(in: container))
        await model.loadLibrary()
        #expect(!model.loadFailed)
        #expect(model.actuallyEmpty)
    }

    @Test func failedOpenCanBeRetriedWithoutReplacingTheContainer() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = makeContainer(in: directory)
        // A missing read-only file makes Core Data reject the open deterministically.
        let descriptions = container.persistentStoreDescriptions
        descriptions[0].isReadOnly = true
        container.persistentStoreDescriptions = descriptions
        #expect(!CoreDataManager.recoverLibraryStore(in: container))
        let model = LibraryViewModel(container: container)
        await model.loadLibrary()
        #expect(model.loadFailed)
        descriptions[0].isReadOnly = false
        container.persistentStoreDescriptions = descriptions
        #expect(CoreDataManager.recoverLibraryStore(in: container))
        await model.loadLibrary()
        #expect(!model.loadFailed)
        #expect(model.actuallyEmpty)
    }

    @Test func reopeningSQLiteRestoresSavedBook() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = makeContainer(in: directory)
        let coordinator = container.persistentStoreCoordinator
        #expect(CoreDataManager.recoverLibraryStore(in: container))
        let store = try #require(coordinator.persistentStores.first)
        let context = container.viewContext
        let manga = MangaObject(context: context)
        manga.title = "Saved book"
        manga.sourceId = "test"
        manga.id = "1"
        LibraryMangaObject(context: context).manga = manga
        let history = HistoryObject(context: context)
        history.sourceId = manga.sourceId
        history.mangaId = manga.id
        history.chapterId = "chapter-2"
        history.progress = 17
        try context.save()
        context.reset()
        try coordinator.remove(store)

        let model = LibraryViewModel(container: container)
        await model.loadLibrary()
        #expect(model.loadFailed)
        #expect(CoreDataManager.recoverLibraryStore(in: container))
        await model.loadLibrary()
        #expect(!model.loadFailed)
        #expect(!model.actuallyEmpty)
        #expect((model.manga + model.pinnedManga).first?.title == "Saved book")
        let entries = try context.fetch(HistoryObject.fetchRequest())
        #expect(entries.count == 1)
        #expect(entries.first?.chapterId == "chapter-2")
        #expect(entries.first?.progress == 17)
        context.reset()
        try coordinator.remove(try #require(coordinator.persistentStores.first))
        await model.loadLibrary()
        #expect(model.loadFailed)
        #expect((model.manga + model.pinnedManga).count == 1)
    }
}
