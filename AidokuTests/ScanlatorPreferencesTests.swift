import AidokuRunner
import CoreData
import Testing
@testable import Aidoku

@Suite struct ScanlatorPreferencesTests {
    private let mangaId = MangaIdentifier(sourceKey: "scanlator-preferences-\(UUID())", mangaKey: "manga")

    private let chapters: [AidokuRunner.Chapter] = [
        .init(key: "3 fast", chapterNumber: 3, scanlators: ["Fast"], language: "en"),
        .init(key: "2 steady", chapterNumber: 2, scanlators: ["Steady"], language: "en"),
        .init(key: "2 fast", chapterNumber: 2, scanlators: ["Fast"], language: "en"),
        .init(key: "1 steady", chapterNumber: 1, scanlators: ["Steady"], language: "en"),
        .init(key: "1 fast", chapterNumber: 1, scanlators: ["Fast"], language: "en")
    ]

    private func keys(
        _ chapters: [AidokuRunner.Chapter],
        order: [String] = ["Steady"],
        ignored: [String] = [],
        opened: Set<String> = []
    ) -> [String] {
        ScanlatorPreferences(order: order, ignored: ignored, deduplicatesChapters: true)
            .filter(chapters, opened: opened)
            .map(\.key)
    }

    @Test func listsDuplicatesByDefault() {
        #expect(ScanlatorPreferences().filter(chapters, opened: []) == chapters)
        #expect(ScanlatorPreferences(order: ["Steady"]).filter(chapters, opened: []) == chapters)
    }

    @Test func sortsNewScanlatorsLast() {
        let preferences = ScanlatorPreferences(order: ["Steady", "Gone", "Fast"])
        #expect(preferences.sorted(["New", "Fast", "Steady"]) == ["Steady", "Fast", "New"])
    }

    @Test func removesSavedScanlators() {
        var preferences = ScanlatorPreferences(order: ["Steady", "Typo"], ignored: ["Typo", "Bad"])
        #expect(preferences.savedScanlators == ["Steady", "Typo", "Bad"])

        preferences.remove("Typo")
        #expect(preferences == .init(order: ["Steady"], ignored: ["Bad"]))
    }

    @Test func fillsGapsWithOtherScanlators() {
        #expect(keys(chapters) == ["3 fast", "2 steady", "1 steady"])
        #expect(keys(chapters, order: ["Fast", "Steady"]) == ["3 fast", "2 fast", "1 fast"])
        #expect(keys(chapters, order: []) == ["3 fast", "2 fast", "1 fast"])
    }

    @Test func hidesIgnoredScanlators() {
        #expect(keys(chapters, order: [], ignored: ["Fast"]) == ["2 steady", "1 steady"])
        #expect(keys(chapters, ignored: ["Steady"]) == ["3 fast", "2 fast", "1 fast"])

        let together: [AidokuRunner.Chapter] = [
            .init(key: "together", chapterNumber: 1, scanlators: ["Steady", "Fast"]),
            .init(key: "unknown", chapterNumber: 1)
        ]
        #expect(keys(together, order: [], ignored: ["Fast", ""]) == ["together"])
    }

    @Test func offersAChoiceOnlyWhenThereIsOne() {
        #expect(!ScanlatorPreferences().hasChoice(for: []))
        #expect(!ScanlatorPreferences().hasChoice(for: [""]))
        #expect(!ScanlatorPreferences(ignored: ["Fast"]).hasChoice(for: ["Steady"]))
        #expect(ScanlatorPreferences().hasChoice(for: ["", "Official"]))
        #expect(ScanlatorPreferences(ignored: ["Steady"]).hasChoice(for: ["Steady"]))
    }

    @Test func keepsTheOpenedChapter() {
        #expect(keys(chapters, opened: ["2 fast"]) == ["3 fast", "2 fast", "1 steady"])
    }

    @Test func prefersUnlockedChapters() {
        var chapters = chapters
        chapters[1].locked = true
        #expect(keys(chapters) == ["3 fast", "2 fast", "1 steady"])
    }

    @Test func keepsChaptersThatOnlyLookAlike() {
        let chapters: [AidokuRunner.Chapter] = [
            .init(key: "part 2", chapterNumber: 1, scanlators: ["Steady"], language: "en"),
            .init(key: "part 1", chapterNumber: 1, scanlators: ["Steady"], language: "en"),
            .init(key: "french", chapterNumber: 1, scanlators: ["Fast"], language: "fr"),
            .init(key: "volume 2", chapterNumber: 1, volumeNumber: 2, scanlators: ["Fast"], language: "en"),
            .init(key: "extra", title: "Extra", scanlators: ["Fast"], language: "en"),
            .init(key: "untitled 1", scanlators: ["Fast"], language: "en"),
            .init(key: "untitled 2", language: "en")
        ]
        #expect(keys(chapters) == chapters.map(\.key))
    }

    @Test func followsTheSourceUntilChanged() {
        let source = ScanlatorPreferences(order: ["Fast"], ignored: ["Bad"])
        source.save(sourceKey: mangaId.sourceKey)
        #expect(ScanlatorPreferences(mangaId: mangaId) == source)

        ScanlatorPreferences(order: ["Steady"], ignored: ["Bad"]).save(mangaId: mangaId)
        ScanlatorPreferences(order: ["Fast"], ignored: ["Worse"], deduplicatesChapters: true)
            .save(sourceKey: mangaId.sourceKey)
        #expect(
            ScanlatorPreferences(mangaId: mangaId)
                == .init(order: ["Steady"], ignored: ["Worse"], deduplicatesChapters: true)
        )
    }

    @Test func countsListedChaptersAsUnread() {
        let container = NSPersistentContainer(
            name: "Aidoku",
            managedObjectModel: CoreDataManager.shared.container.managedObjectModel
        )
        container.persistentStoreDescriptions = [.init(url: URL(fileURLWithPath: "/dev/null"))]
        container.loadPersistentStores { _, error in
            #expect(error == nil)
        }
        let context = container.newBackgroundContext()
        let manager = CoreDataManager.shared
        ScanlatorPreferences(order: ["Steady"], deduplicatesChapters: true).save(mangaId: mangaId)

        context.performAndWait {
            manager.addToLibrary(
                manga: .init(sourceKey: mangaId.sourceKey, key: mangaId.mangaKey, title: "Title"),
                chapters: chapters,
                context: context
            )
            manager.setProgress(
                0,
                chapterId: .init(sourceKey: mangaId.sourceKey, mangaKey: mangaId.mangaKey, chapterKey: "2 fast"),
                dateRead: .now,
                completed: true,
                context: context
            )
            let listed = manager.getListedChapters(mangaId: mangaId, lang: nil, scanlators: nil, context: context)
            #expect(listed.map(\.id) == ["3 fast", "2 fast", "1 steady"])
            #expect(manager.unreadCount(mangaId: mangaId, lang: nil, scanlators: nil, context: context) == 2)
            #expect(manager.unreadCount(mangaId: mangaId, lang: nil, scanlators: ["Fast"], context: context) == 2)
        }
    }
}
