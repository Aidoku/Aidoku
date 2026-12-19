//
//  SumidokuApi.swift
//  Aidoku
//

import Foundation

actor SumidokuApi {
    func getState(sourceKey: String, seriesId: String) async throws -> TrackState? {
        guard let mangaId = Int(seriesId) else { throw SumidokuTrackerError.invalidId }

        let helper = SumidokuHelper(sourceKey: sourceKey)
        let chapters: [SumidokuChapter] = try await helper.request(path: "api/v1/manga/\(mangaId)/chapters")

        let lastReadChapter = chapters
            .filter { $0.isRead == true }
            .compactMap(\.chapterNumber)
            .max()
        // chapterCount counts chapter entries (e.g. one per scanlator), so derive the
        // total from chapter numbers to keep it in the same unit as lastReadChapter
        let totalChapters = chapters.compactMap(\.chapterNumber).max().map { Int(floor($0)) }

        return .init(
            lastReadChapter: lastReadChapter,
            totalChapters: totalChapters
        )
    }

    func update(sourceKey: String, seriesId: String, update: TrackUpdate) async throws {
        guard
            let mangaId = Int(seriesId),
            let lastReadChapter = update.lastReadChapter
        else {
            return
        }

        let helper = SumidokuHelper(sourceKey: sourceKey)
        let chapters: [SumidokuChapter] = try await helper.request(path: "api/v1/manga/\(mangaId)/chapters")
        let ids = chapters
            .filter { chapter in
                guard chapter.locked != true, let chapterNumber = chapter.chapterNumber else { return false }
                return chapterNumber <= lastReadChapter
            }
            .map(\.id)
        guard !ids.isEmpty else { return }

        let _: SumidokuUpdatedResponse = try await helper.request(
            path: "api/v1/chapter/batch",
            method: "POST",
            body: SumidokuBatchProgressRequest(chapterIds: ids, isRead: true)
        )
    }

    func updateReadProgress(
        sourceKey: String,
        chapterId: Int,
        progress: ChapterReadProgress
    ) async throws {
        let helper = SumidokuHelper(sourceKey: sourceKey)
        let patch: SumidokuProgressPatch = if progress.completed {
            // keep the stored page when marking a chapter as read
            .init(lastPageRead: nil, isRead: true)
        } else if progress.page <= 0 {
            // a bare isRead:false clears the reading trace on Sumidoku (mark unread)
            .init(lastPageRead: nil, isRead: false)
        } else {
            // Aidoku pages are 1-based; Sumidoku lastPageRead is 0-based
            .init(lastPageRead: progress.page - 1, isRead: false)
        }

        let _: SumidokuChapterProgress = try await helper.request(
            path: "api/v1/chapter/\(chapterId)",
            method: "PATCH",
            body: patch
        )
    }

    func getSeriesReadProgress(sourceKey: String, seriesId: String) async throws -> [String: ChapterReadProgress] {
        guard let mangaId = Int(seriesId) else { throw SumidokuTrackerError.invalidId }

        let helper = SumidokuHelper(sourceKey: sourceKey)
        let chapters: [SumidokuChapter] = try await helper.request(path: "api/v1/manga/\(mangaId)/chapters")

        var result: [String: ChapterReadProgress] = [:]
        for chapter in chapters {
            let isRead = chapter.isRead ?? false
            let lastPageRead = chapter.lastPageRead ?? 0
            guard isRead || lastPageRead > 0 else { continue }
            result["\(chapter.id)"] = .init(
                completed: isRead,
                page: isRead ? max(chapter.pageCount ?? 0, lastPageRead + 1) : lastPageRead + 1,
                date: chapter.lastReadAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            )
        }
        return result
    }
}
