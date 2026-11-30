//
//  YearInReviewModels.swift
//  Aidoku
//
//  Created by skitty on 11/29/26.
//

import Foundation

enum YearInReviewConfiguration {
    static let year = 2026
    static let version = 1

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static let periodStart = utcCalendar.date(from: DateComponents(year: year, month: 1, day: 1))!
    static let periodEnd = utcCalendar.date(from: DateComponents(year: year, month: 12, day: 1))!
    static let dayCount = utcCalendar.dateComponents([.day], from: periodStart, to: periodEnd).day!
    static let availabilityEnd = utcCalendar.date(from: DateComponents(year: year + 1, month: 1, day: 1))!

    static func canGenerate(at verifiedDate: Date) -> Bool {
        verifiedDate >= periodEnd && verifiedDate < availabilityEnd
    }
}

struct YearInReviewSnapshot: Codable, Sendable {
    let version: Int
    let year: Int
    let periodStart: Date
    let periodEnd: Date
    let timeZoneIdentifier: String
    let generatedAt: Date
    let summary: YearInReviewSummary?

    init(summary: YearInReviewSummary?, timeZone: TimeZone, generatedAt: Date) {
        version = YearInReviewConfiguration.version
        year = YearInReviewConfiguration.year
        periodStart = YearInReviewConfiguration.periodStart
        periodEnd = YearInReviewConfiguration.periodEnd
        timeZoneIdentifier = timeZone.identifier
        self.generatedAt = generatedAt
        self.summary = summary
    }
}

struct YearInReviewSummary: Codable, Sendable {
    let minutesRead: Int
    let chaptersRead: Int
    let longestStreak: Int
    let mostReadSeries: [Series]
    let monthlyMinutesRead: MonthData
    let monthlyMostReadSeries: [Int: Series]
    let mostActiveDay: Day
    var shareImagePaths: [String] = []

    var allSeries: [Series] {
        mostReadSeries + mostActiveDay.series + monthlyMostReadSeries.sorted { $0.key < $1.key }.map(\.value)
    }

    func mapSeries(_ transform: (Series) -> Series) -> Self {
        Self(
            minutesRead: minutesRead,
            chaptersRead: chaptersRead,
            longestStreak: longestStreak,
            mostReadSeries: mostReadSeries.map(transform),
            monthlyMinutesRead: monthlyMinutesRead,
            monthlyMostReadSeries: monthlyMostReadSeries.mapValues(transform),
            mostActiveDay: .init(
                date: mostActiveDay.date,
                minutesRead: mostActiveDay.minutesRead,
                chaptersRead: mostActiveDay.chaptersRead,
                series: mostActiveDay.series.map(transform)
            ),
            shareImagePaths: shareImagePaths
        )
    }

    var mostActiveDayCoverUrl: URL? {
        let series = mostActiveDay.series
            .filter { $0.coverUrl != nil }
            .sorted { $0.minutesRead > $1.minutesRead }
        return (series.first { $0.id != mostReadSeries.first?.id } ?? series.first)?.coverUrl
    }

    struct Series: Sendable {
        let id: MangaIdentifier
        let title: String
        let coverUrl: URL?
        let minutesRead: Int
    }

    struct Day: Codable, Sendable {
        let date: Date
        let minutesRead: Int
        let chaptersRead: Int
        let series: [Series]
    }
}

extension YearInReviewSummary.Series: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, coverUrl, minutesRead
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(MangaIdentifier.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        minutesRead = try container.decode(Int.self, forKey: .minutesRead)

        let url = try container.decodeIfPresent(URL.self, forKey: .coverUrl)
        if let url, url.scheme == nil {
            let root = YearInReviewStore.directory.standardizedFileURL
            guard
                let resolved = URL(string: url.relativeString, relativeTo: root.appendingPathComponent("", isDirectory: true)),
                resolved.isFileURL,
                resolved.host == root.host,
                resolved.standardizedFileURL.path.hasPrefix(root.path + "/")
            else {
                throw DecodingError.dataCorruptedError(
                    forKey: .coverUrl,
                    in: container,
                    debugDescription: "Relative cover URL escapes the review directory."
                )
            }
            coverUrl = resolved.absoluteURL.standardizedFileURL
        } else {
            coverUrl = url
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(minutesRead, forKey: .minutesRead)

        var coverUrl = coverUrl
        if let url = coverUrl, url.isFileURL {
            let rootPath = YearInReviewStore.directory.standardizedFileURL.path + "/"
            let path = url.standardizedFileURL.path
            if path.hasPrefix(rootPath) {
                let relativePath = String(path.dropFirst(rootPath.count))
                coverUrl = URL(string: "./" + relativePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)
            }
        }
        try container.encodeIfPresent(coverUrl, forKey: .coverUrl)
    }
}
