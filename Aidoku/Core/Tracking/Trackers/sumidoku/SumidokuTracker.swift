//
//  SumidokuTracker.swift
//  Aidoku
//

import AidokuRunner
import Foundation

final class SumidokuTracker: EnhancedTracker, PageTracker {
    let id = "sumidoku"
    let name = NSLocalizedString("SUMIDOKU")
    let icon = PlatformImage(named: "sumidoku")
    let isLoggedIn = true

    private let api = SumidokuApi()
    private let idSeparator: Character = "|"

    func getTrackerInfo() -> TrackerInfo {
        .init(supportedStatuses: [], scoreType: .tenPoint, scoreOptions: [])
    }

    func register(trackId: String, highestChapterRead: Float?, earliestReadDate _: Date?) async throws -> String? {
        guard let highestChapterRead else { return nil }
        let (sourceKey, seriesId) = try getIdParts(from: trackId)

        let state = try? await api.getState(sourceKey: sourceKey, seriesId: seriesId)
        if state?.lastReadChapter == nil || highestChapterRead > state?.lastReadChapter ?? 0 {
            try await api.update(
                sourceKey: sourceKey,
                seriesId: seriesId,
                update: .init(lastReadChapter: highestChapterRead)
            )
        }

        return nil
    }

    func update(trackId: String, update: TrackUpdate) async throws {
        let (sourceKey, seriesId) = try getIdParts(from: trackId)
        try await api.update(
            sourceKey: sourceKey,
            seriesId: seriesId,
            update: update
        )
    }

    func getState(trackId: String) async throws -> TrackState {
        let (sourceKey, seriesId) = try getIdParts(from: trackId)
        guard let state = try await api.getState(sourceKey: sourceKey, seriesId: seriesId) else {
            throw SumidokuTrackerError.getStateFailed
        }
        return state
    }

    func search(for manga: AidokuRunner.Manga, includeNsfw _: Bool) async throws -> [TrackSearchItem] {
        let state = try await api.getState(sourceKey: manga.sourceKey, seriesId: manga.key)
        if state != nil {
            return [.init(id: "\(manga.sourceKey)\(idSeparator)\(manga.key)", tracked: true)]
        } else {
            return []
        }
    }

    func getUrl(trackId _: String) async -> URL? {
        nil
    }

    func canRegister(mangaId: MangaIdentifier) -> Bool {
        mangaId.sourceKey.hasPrefix(SumidokuSourceRunner.sourceKeyPrefix)
            && !UserDefaults.standard.bool(forKey: "\(mangaId.sourceKey).disableTracking")
    }

    func setProgress(trackId: String, chapterId: ChapterIdentifier, progress: ChapterReadProgress) async throws {
        let (sourceKey, _) = try getIdParts(from: trackId)
        guard let chapterId = Int(chapterId.chapterKey) else {
            throw SumidokuTrackerError.invalidId
        }
        try await api.updateReadProgress(
            sourceKey: sourceKey,
            chapterId: chapterId,
            progress: progress
        )
    }

    func getProgress(trackId: String, chapters _: [AidokuRunner.Chapter]) async throws -> [String: ChapterReadProgress] {
        let (sourceKey, seriesId) = try getIdParts(from: trackId)
        return try await api.getSeriesReadProgress(sourceKey: sourceKey, seriesId: seriesId)
    }

    func logout() {
        fatalError("logout not implemented for sumidoku tracker")
    }

    func removeTrackItems(sourceKey: String) async {
        await CoreDataManager.shared.container.performBackgroundTask { context in
            let request = TrackObject.fetchRequest()
            request.predicate = NSPredicate(
                format: "trackerId == %@",
                self.id
            )
            do {
                let items = try? context.fetch(request)
                guard let items else { return }
                for item in items {
                    guard let id = item.id else { continue }
                    let (itemSourceKey, _) = try self.getIdParts(from: id)
                    if itemSourceKey == sourceKey {
                        context.delete(item)
                    }
                }
                try context.save()
            } catch {
                LogManager.logger.error("Error removing sumidoku track items: \(error)")
            }
        }
    }
}

extension SumidokuTracker {
    private func getIdParts(from id: String) throws -> (sourceKey: String, seriesId: String) {
        let split = id.split(separator: idSeparator, maxSplits: 2).map(String.init)
        guard split.count == 2 else { throw SumidokuTrackerError.invalidId }
        return (sourceKey: split[0], seriesId: split[1])
    }
}

enum SumidokuTrackerError: Error {
    case invalidId
    case getStateFailed
}
