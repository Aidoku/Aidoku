//
//  HomeView+ViewModel.swift
//  Aidoku
//

import AidokuRunner
import Combine
import Foundation

/// A manga shown on the home page.
struct HomeItem: Identifiable {
    let id: String
    let mangaId: MangaIdentifier
    let title: String
    let cover: String
    let sourceName: String?
    let source: AidokuRunner.Source?
    var subtitle: String?
    var time: String?
    var progress: Double?
}

/// A source installed in the app, shown in the home page's source rail.
struct HomeSource: Identifiable {
    let id: String
    let info: SourceInfo
}

extension HomeView {
    @MainActor
    final class ViewModel: ObservableObject {
        @Published private(set) var continueReading: [HomeItem] = []
        @Published private(set) var updates: [HomeItem] = []
        @Published private(set) var sources: [HomeSource] = []
        @Published private(set) var isLoading = true

        private var sourceCache: [String: AidokuRunner.Source] = [:]
        private var didLoad = false
        private var cancellables = Set<AnyCancellable>()

        init() {
            observe()
        }

        func loadIfNeeded() async {
            guard !didLoad else { return }
            didLoad = true
            await reload()
        }

        func reload() async {
            await loadSources()
            await loadHistory()
            await loadUpdates()
            isLoading = false
        }

        // MARK: Loading

        private func loadSources() async {
            let infos = await SourceManager.shared.getSourceInfos(includeDisabled: false)
            var cache: [String: AidokuRunner.Source] = [:]
            for info in infos {
                if let source = await SourceManager.shared.source(for: info.sourceId) {
                    cache[info.sourceId] = source
                }
            }
            sourceCache = cache

            let pinned = AppSettings.browse.pinnedList.get()
            let ordered = infos.sorted { lhs, rhs in
                let lhsPinned = pinned.firstIndex(of: lhs.sourceId)
                let rhsPinned = pinned.firstIndex(of: rhs.sourceId)
                switch (lhsPinned, rhsPinned) {
                    case let (.some(lhsIndex), .some(rhsIndex)):
                        return lhsIndex < rhsIndex
                    case (.some, .none):
                        return true
                    case (.none, .some):
                        return false
                    case (.none, .none):
                        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
            }
            sources = ordered.map { HomeSource(id: $0.sourceId, info: $0) }
        }

        private struct StoredHistory {
            let mangaId: MangaIdentifier
            let title: String
            let cover: String
            let chapterNumber: Double?
            let page: Int
            let total: Int
            let date: Date?
        }

        private func loadHistory() async {
            let entries: [StoredHistory] = await CoreDataManager.shared.container.performBackgroundTask { context in
                var seen = Set<MangaIdentifier>()
                var result: [StoredHistory] = []
                let history = CoreDataManager.shared.getRecentHistory(limit: 60, offset: 0, context: context)
                for object in history {
                    let mangaId = object.identifier.mangaIdentifier
                    guard seen.insert(mangaId).inserted else { continue }
                    guard let manga = CoreDataManager.shared.getManga(mangaId: mangaId, context: context) else {
                        continue
                    }
                    result.append(StoredHistory(
                        mangaId: mangaId,
                        title: manga.title,
                        cover: manga.cover ?? "",
                        chapterNumber: object.chapter?.chapter?.doubleValue,
                        page: Int(object.progress),
                        total: Int(object.total),
                        date: object.dateRead
                    ))
                    if result.count >= 20 {
                        break
                    }
                }
                return result
            }

            continueReading = entries.map { entry in
                HomeItem(
                    id: identity(for: entry.mangaId),
                    mangaId: entry.mangaId,
                    title: entry.title,
                    cover: entry.cover,
                    sourceName: displayName(for: entry.mangaId.sourceKey),
                    source: sourceCache[entry.mangaId.sourceKey],
                    subtitle: chapterLabel(entry.chapterNumber),
                    time: relativeDate(entry.date),
                    progress: progress(page: entry.page, total: entry.total)
                )
            }
        }

        private struct StoredUpdate {
            let mangaId: MangaIdentifier
            let title: String
            let cover: String
            let chapterNumber: Double?
            let date: Date?
        }

        private func loadUpdates() async {
            let entries: [StoredUpdate] = await CoreDataManager.shared.container.performBackgroundTask { context in
                var seen = Set<MangaIdentifier>()
                var result: [StoredUpdate] = []
                let updateObjects = CoreDataManager.shared.getRecentMangaUpdates(limit: 40, offset: 0, context: context)
                for object in updateObjects {
                    let mangaId = object.identifier.mangaIdentifier
                    guard seen.insert(mangaId).inserted else { continue }
                    guard let manga = CoreDataManager.shared.getManga(mangaId: mangaId, context: context) else {
                        continue
                    }
                    result.append(StoredUpdate(
                        mangaId: mangaId,
                        title: manga.title,
                        cover: manga.cover ?? "",
                        chapterNumber: object.chapter?.chapter?.doubleValue,
                        date: object.date
                    ))
                    if result.count >= 20 {
                        break
                    }
                }
                return result
            }

            updates = entries.map { entry in
                HomeItem(
                    id: identity(for: entry.mangaId),
                    mangaId: entry.mangaId,
                    title: entry.title,
                    cover: entry.cover,
                    sourceName: displayName(for: entry.mangaId.sourceKey),
                    source: sourceCache[entry.mangaId.sourceKey],
                    subtitle: chapterLabel(entry.chapterNumber),
                    time: relativeDate(entry.date),
                    progress: nil
                )
            }
        }

        // MARK: Observing

        private func observe() {
            NotificationCenter.default.publisher(for: .updateHistory)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        await self?.loadHistory()
                    }
                }
                .store(in: &cancellables)

            NotificationCenter.default.publisher(for: .updateLibrary)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        await self?.loadUpdates()
                    }
                }
                .store(in: &cancellables)

            NotificationCenter.default.publisher(for: .updateSourceList)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        await self?.loadSources()
                    }
                }
                .store(in: &cancellables)
        }

        // MARK: Helpers

        private func identity(for mangaId: MangaIdentifier) -> String {
            "\(mangaId.sourceKey).\(mangaId.mangaKey)"
        }

        private func displayName(for sourceKey: String) -> String? {
            if let name = sources.first(where: { $0.id == sourceKey })?.info.name {
                return name
            }
            return SourceCatalog.name(for: sourceKey)
        }

        private func chapterLabel(_ number: Double?) -> String? {
            guard let number, number >= 0 else { return nil }
            return String(format: NSLocalizedString("CH_X"), number)
        }

        private func progress(page: Int, total: Int) -> Double? {
            guard total > 0, page > 0 else { return nil }
            return min(1, max(0, Double(page) / Double(total)))
        }

        private func relativeDate(_ date: Date?) -> String? {
            guard let date else { return nil }
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            return formatter.localizedString(for: date, relativeTo: Date())
        }
    }
}
