import AidokuRunner
import Foundation

struct ScanlatorPreferences: Equatable {
    var order: [String] = []
    var ignored: [String] = []
    var deduplicatesChapters = false

    var listsEverything: Bool {
        !deduplicatesChapters && ignored.isEmpty
    }
}

extension ScanlatorPreferences {
    init(sourceKey: String) {
        order = Self.orderKey(sourceKey: sourceKey).get()
        ignored = Self.ignoredKey(sourceKey: sourceKey).get()
        deduplicatesChapters = Self.deduplicatesKey(sourceKey: sourceKey).get()
    }

    init(mangaId: MangaIdentifier) {
        let source = Self(sourceKey: mangaId.sourceKey)
        order = Self.orderKey(mangaId: mangaId).get() ?? source.order
        ignored = Self.ignoredKey(mangaId: mangaId).get() ?? source.ignored
        deduplicatesChapters = Self.deduplicatesKey(mangaId: mangaId).get() ?? source.deduplicatesChapters
    }

    func save(sourceKey: String) {
        Self.orderKey(sourceKey: sourceKey).set(order)
        Self.ignoredKey(sourceKey: sourceKey).set(ignored)
        Self.deduplicatesKey(sourceKey: sourceKey).set(deduplicatesChapters)
    }

    func save(mangaId: MangaIdentifier) {
        let source = Self(sourceKey: mangaId.sourceKey)
        Self.orderKey(mangaId: mangaId).set(order == source.order ? nil : order)
        Self.ignoredKey(mangaId: mangaId).set(ignored == source.ignored ? nil : ignored)
        Self.deduplicatesKey(mangaId: mangaId).set(deduplicatesChapters == source.deduplicatesChapters ? nil : deduplicatesChapters)
    }

    private static func orderKey(sourceKey: String) -> SettingsKey<[String]> {
        .init("\(sourceKey).scanlatorOrder", default: [])
    }

    private static func ignoredKey(sourceKey: String) -> SettingsKey<[String]> {
        .init("\(sourceKey).ignoredScanlators", default: [])
    }

    private static func deduplicatesKey(sourceKey: String) -> SettingsKey<Bool> {
        .init("\(sourceKey).deduplicatesChapters", default: false)
    }

    private static func orderKey(mangaId: MangaIdentifier) -> SettingsKey<[String]?> {
        .init("Manga.scanlatorOrder.\(mangaId)")
    }

    private static func ignoredKey(mangaId: MangaIdentifier) -> SettingsKey<[String]?> {
        .init("Manga.ignoredScanlators.\(mangaId)")
    }

    private static func deduplicatesKey(mangaId: MangaIdentifier) -> SettingsKey<Bool?> {
        .init("Manga.deduplicatesChapters.\(mangaId)")
    }
}

extension ScanlatorPreferences {
    var savedScanlators: [String] {
        order + ignored.filter { !order.contains($0) }
    }

    mutating func remove(_ scanlator: String) {
        order.removeAll { $0 == scanlator }
        ignored.removeAll { $0 == scanlator }
    }

    func sorted(_ scanlators: [String]) -> [String] {
        order.filter(scanlators.contains) + scanlators.filter { !order.contains($0) }
    }

    func filter(_ chapters: [AidokuRunner.Chapter], opened: Set<String>) -> [AidokuRunner.Chapter] {
        removeDuplicates(from: chapters.filter { !ignores($0) }, opened: opened)
    }

    func hasChoice(for scanlators: [String]) -> Bool {
        scanlators.count > 1 || scanlators.contains(where: ignored.contains)
    }

    func ignores(_ chapter: AidokuRunner.Chapter) -> Bool {
        chapter.scanlatorNames.allSatisfy(ignored.contains)
    }

    private func removeDuplicates(
        from chapters: [AidokuRunner.Chapter],
        opened: Set<String>
    ) -> [AidokuRunner.Chapter] {
        guard deduplicatesChapters else { return chapters }

        let scanlators = sorted(chapters.flatMap(\.scanlatorNames).sortedByFrequency())
        let ranks = Dictionary(
            scanlators.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )

        func priority(of chapter: AidokuRunner.Chapter) -> (Int, Int, Int) {
            (
                opened.contains(chapter.key) ? 0 : 1,
                chapter.locked ? 1 : 0,
                chapter.scanlatorNames.compactMap { ranks[$0] }.min() ?? .max
            )
        }

        let listedScanlators = Dictionary(grouping: chapters, by: \.duplicateKey).mapValues { duplicates in
            duplicates.min { priority(of: $0) < priority(of: $1) }?.scanlatorNames
        }
        return chapters.filter { $0.scanlatorNames == listedScanlators[$0.duplicateKey] }
    }
}
