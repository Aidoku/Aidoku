//
//  YearInReviewBuilder.swift
//  Aidoku
//
//  Created by skitty on 11/29/26.
//

import AidokuRunner
import CoreData
import Foundation

enum YearInReviewBuilder {
    enum LoadError: Error {
        case storesNotReady
    }

    nonisolated static func buildSummary(timeZone: TimeZone) async throws -> YearInReviewSummary? {
        let container = CoreDataManager.shared.container
        typealias Input = (sessions: [Session], metadata: [MangaIdentifier: SeriesMetadata])
        let result: Result<Input, Error> = await container.performBackgroundTask { context in
            Result {
                try context.setQueryGenerationFrom(.current) // lock fetches to consistent snapshot
                let sessions = try fetchSessions(context: context)
                let metadata = try fetchMetadata(for: Set(sessions.map(\.chapterID.mangaIdentifier)), context: context)
                return (sessions, metadata)
            }
        }
        let (sessions, metadata) = try result.get()
        try Task.checkCancellation()
        guard let summary = build(sessions: sessions, metadata: metadata, timeZone: timeZone) else { return nil }
        return try await fetchMissingMetadata(in: summary, cached: metadata)
    }
}

extension YearInReviewBuilder {
    private struct Session: Sendable {
        let chapterID: ChapterIdentifier
        let startDate: Date?
        let endDate: Date
        let pagesRead: Int
        let totalPages: Int?
        let isCompleted: Bool
    }

    private struct SeriesMetadata: Sendable {
        let title: String
        let coverURL: URL?
    }

    private struct ChapterMonth: Hashable {
        let chapterID: ChapterIdentifier
        let year: Int
        let month: Int
        let totalPages: Int?
        let isCompleted: Bool
    }

    private static func build(
        sessions: [Session],
        metadata: [MangaIdentifier: SeriesMetadata],
        timeZone: TimeZone,
        chapterCalendar: Calendar = .current
    ) -> YearInReviewSummary? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var chapterCalendar = chapterCalendar
        chapterCalendar.timeZone = timeZone

        let start = YearInReviewConfiguration.periodStart
        let end = YearInReviewConfiguration.periodEnd

        var seriesSeconds: [MangaIdentifier: TimeInterval] = [:]
        var daySeconds: [Date: TimeInterval] = [:]
        var daySeriesSeconds: [Date: [MangaIdentifier: TimeInterval]] = [:]
        var monthSeconds: [Int: TimeInterval] = [:]
        var monthSeriesSeconds: [Int: [MangaIdentifier: TimeInterval]] = [:]
        var chapterPages: [ChapterMonth: Int] = [:]
        var dayChapterPages: [Date: [ChapterMonth: Int]] = [:]

        for session in sessions {
            guard session.endDate.timeIntervalSinceReferenceDate.isFinite else { continue }
            let identifier = session.chapterID.mangaIdentifier
            let endsInPeriod = session.endDate >= start && session.endDate < end

            // count pages read
            if endsInPeriod {
                // a chapter may count once per month, with its current total pages/completed metadata (same as insights)
                let components = chapterCalendar.dateComponents([.year, .month], from: session.endDate)
                let key = ChapterMonth(
                    chapterID: session.chapterID,
                    year: components.year!,
                    month: components.month!,
                    totalPages: session.totalPages,
                    isCompleted: session.isCompleted
                )
                chapterPages[key, default: 0] += session.pagesRead
                let day = calendar.startOfDay(for: session.endDate)
                dayChapterPages[day, default: [:]][key, default: 0] += session.pagesRead
            }

            // count time spent reading
            guard session.pagesRead > 0 else { continue }
            guard
                let sessionStart = session.startDate,
                sessionStart.timeIntervalSinceReferenceDate.isFinite,
                sessionStart < session.endDate
            else {
                if endsInPeriod {
                    let day = calendar.startOfDay(for: session.endDate)
                    seriesSeconds[identifier, default: 0] += 0
                    daySeconds[day, default: 0] += 0
                    daySeriesSeconds[day, default: [:]][identifier, default: 0] += 0
                }
                continue
            }
            var cursor = max(sessionStart, start)
            let clippedEnd = min(session.endDate, end)
            guard cursor < clippedEnd else { continue }

            // iterate through each day (by local time zone) contained within year in review period
            while cursor < clippedEnd {
                let day = calendar.startOfDay(for: cursor)
                guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day), nextDay > cursor else { break }
                let segmentEnd = min(nextDay, clippedEnd)
                let duration = segmentEnd.timeIntervalSince(cursor)

                seriesSeconds[identifier, default: 0] += duration
                daySeconds[day, default: 0] += duration
                daySeriesSeconds[day, default: [:]][identifier, default: 0] += duration

                let month = calendar.component(.month, from: cursor)
                monthSeconds[month, default: 0] += duration
                monthSeriesSeconds[month, default: [:]][identifier, default: 0] += duration

                cursor = segmentEnd
            }
        }

        // ensure we have a "most active day" (there must be any time spent reading on any day in the period)
        guard
            !seriesSeconds.isEmpty,
            let activeDay = daySeconds.max(by: {
                $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value
            })?.key
        else {
            return nil
        }

        func rankedSeries(_ seconds: [MangaIdentifier: TimeInterval]) -> [YearInReviewSummary.Series] {
            seconds.keys.sorted {
                // sort by seconds, then source key, then manga key
                let left = seconds[$0, default: 0]
                let right = seconds[$1, default: 0]
                if left != right {
                    return left > right
                }
                if $0.sourceKey != $1.sourceKey {
                    return $0.sourceKey < $1.sourceKey
                }
                return $0.mangaKey < $1.mangaKey
            }.map { identifier in
                YearInReviewSummary.Series(
                    id: identifier,
                    title: metadata[identifier]?.title ?? identifier.mangaKey,
                    coverUrl: metadata[identifier]?.coverURL,
                    minutesRead: minutes(seconds[identifier, default: 0])
                )
            }
        }

        let chaptersRead = completedChapterCount(chapterPages)
        let months = MonthData(
            january: minutes(monthSeconds[1, default: 0]),
            february: minutes(monthSeconds[2, default: 0]),
            march: minutes(monthSeconds[3, default: 0]),
            april: minutes(monthSeconds[4, default: 0]),
            may: minutes(monthSeconds[5, default: 0]),
            june: minutes(monthSeconds[6, default: 0]),
            july: minutes(monthSeconds[7, default: 0]),
            august: minutes(monthSeconds[8, default: 0]),
            september: minutes(monthSeconds[9, default: 0]),
            october: minutes(monthSeconds[10, default: 0]),
            november: minutes(monthSeconds[11, default: 0]),
            december: minutes(monthSeconds[12, default: 0])
        )
        return YearInReviewSummary(
            minutesRead: minutes(seriesSeconds.values.reduce(0, +)),
            chaptersRead: chaptersRead,
            longestStreak: longestStreak(days: daySeconds.keys.sorted(), calendar: calendar),
            mostReadSeries: Array(rankedSeries(seriesSeconds).prefix(5)),
            monthlyMinutesRead: months,
            monthlyMostReadSeries: monthSeriesSeconds.compactMapValues { rankedSeries($0).first },
            mostActiveDay: .init(
                date: activeDay,
                minutesRead: minutes(daySeconds[activeDay, default: 0]),
                chaptersRead: completedChapterCount(dayChapterPages[activeDay, default: [:]]),
                series: rankedSeries(daySeriesSeconds[activeDay, default: [:]])
            )
        )
    }

    private static func completedChapterCount(_ pages: [ChapterMonth: Int]) -> Int {
        pages.reduce(into: 0) { count, item in
            if let total = item.key.totalPages {
                if item.value >= total {
                    count += 1
                }
            } else if item.key.isCompleted {
                count += 1
            }
        }
    }

    private static func minutes(_ seconds: TimeInterval) -> Int {
        Int(seconds / 60)
    }

    private static func longestStreak(days: [Date], calendar: Calendar) -> Int {
        guard days.count > 1 else { return 0 }
        var current = 1
        var longest = 1
        for (previous, day) in zip(days, days.dropFirst()) {
            if calendar.dateComponents([.day], from: previous, to: day).day == 1 {
                current += 1
                longest = max(longest, current)
            } else {
                current = 1
            }
        }
        return longest > 1 ? longest : 0
    }
}

extension YearInReviewBuilder {
    private static func fetchSessions(context: NSManagedObjectContext) throws -> [Session] {
        let request = NSFetchRequest<NSDictionary>(entityName: "ReadingSession")
        request.resultType = .dictionaryResultType
        request.predicate = NSPredicate(
            format: "(endDate >= %@ AND endDate < %@) OR (startDate < %@ AND endDate > %@)",
            YearInReviewConfiguration.periodStart as NSDate,
            YearInReviewConfiguration.periodEnd as NSDate,
            YearInReviewConfiguration.periodEnd as NSDate,
            YearInReviewConfiguration.periodStart as NSDate
        )
        request.propertiesToFetch = [
            "startDate", "endDate", "pagesRead",
            "history.sourceId", "history.mangaId", "history.chapterId",
            "history.total", "history.completed"
        ]
        return try context.fetch(request).compactMap { row in
            guard
                let source = row["history.sourceId"] as? String,
                let manga = row["history.mangaId"] as? String,
                let chapter = row["history.chapterId"] as? String,
                let endDate = row["endDate"] as? Date,
                let pages = row["pagesRead"] as? Int
            else {
                return nil
            }
            return Session(
                chapterID: .init(sourceKey: source, mangaKey: manga, chapterKey: chapter),
                startDate: row["startDate"] as? Date,
                endDate: endDate,
                pagesRead: pages,
                totalPages: row["history.total"] as? Int,
                isCompleted: row["history.completed"] as? Bool ?? false
            )
        }
    }

    private static func fetchMetadata(
        for identifiers: Set<MangaIdentifier>,
        context: NSManagedObjectContext
    ) throws -> [MangaIdentifier: SeriesMetadata] {
        let keys = Array(Set(identifiers.map(\.mangaKey)))
        var metadata: [MangaIdentifier: SeriesMetadata] = [:]
        for offset in stride(from: 0, to: keys.count, by: 500) {
            let request = NSFetchRequest<NSDictionary>(entityName: "Manga")
            request.resultType = .dictionaryResultType
            request.propertiesToFetch = ["sourceId", "id", "title", "cover"]
            request.predicate = NSPredicate(format: "id IN %@", Array(keys[offset..<min(offset + 500, keys.count)]))
            for row in try context.fetch(request) {
                guard
                    let source = row["sourceId"] as? String,
                    let key = row["id"] as? String
                else {
                    continue
                }
                let identifier = MangaIdentifier(sourceKey: source, mangaKey: key)
                guard identifiers.contains(identifier) else { continue }
                metadata[identifier] = SeriesMetadata(
                    title: row["title"] as? String ?? "",
                    coverURL: (row["cover"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
                )
            }
        }
        return metadata
    }

    // fetch data from sources that's not available in coredata (missing titles and cover images)
    nonisolated private static func fetchMissingMetadata(
        in summary: YearInReviewSummary,
        cached: [MangaIdentifier: SeriesMetadata]
    ) async throws -> YearInReviewSummary {
        var metadata = cached
        var attempted = Set<MangaIdentifier>()
        for series in summary.allSeries {
            try Task.checkCancellation()
            guard attempted.insert(series.id).inserted else { continue }
            let existing = metadata[series.id]
            let title = nonEmptyTitle(existing?.title)
            guard title == nil || existing?.coverURL == nil else { continue }
            guard let source = await SourceManager.shared.source(for: series.id.sourceKey) else {
                try Task.checkCancellation()
                LogManager.logger.info("YearInReview metadata unavailable: source missing for \(series.id)")
                continue
            }
            do {
                let manga = try await source.getMangaUpdate(
                    manga: AidokuRunner.Manga(sourceKey: series.id.sourceKey, key: series.id.mangaKey, title: title ?? ""),
                    needsDetails: true,
                    needsChapters: false
                )
                try Task.checkCancellation()
                metadata[series.id] = SeriesMetadata(
                    title: title ?? nonEmptyTitle(manga.title) ?? series.id.mangaKey,
                    coverURL: existing?.coverURL ?? manga.cover.flatMap { $0.isEmpty ? nil : URL(string: $0) }
                )
            } catch {
                try Task.checkCancellation()
                LogManager.logger.info("YearInReview metadata fetch failed for \(series.id): \(error)")
            }
        }
        try Task.checkCancellation()

        func enriched(_ series: YearInReviewSummary.Series) -> YearInReviewSummary.Series {
            .init(
                id: series.id,
                title: nonEmptyTitle(metadata[series.id]?.title) ?? nonEmptyTitle(series.title) ?? series.id.mangaKey,
                coverUrl: metadata[series.id]?.coverURL ?? series.coverUrl,
                minutesRead: series.minutesRead
            )
        }
        return summary.mapSeries(enriched)
    }

    private static func nonEmptyTitle(_ title: String?) -> String? {
        title.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }
}
