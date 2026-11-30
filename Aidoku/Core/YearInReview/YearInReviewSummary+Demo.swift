//
//  YearInReviewSummary+Demo.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import Foundation

#if DEBUG
extension YearInReviewSummary {
    private static let anilistCoverCDN = "https://s4.anilist.co/file/anilistcdn/media/manga/cover/medium"

    // swiftlint:disable line_length
    private static let series1: Series = .init(id: .init(sourceKey: "", mangaKey: "1"), title: "Akira Failing In Love", coverUrl: .init(string: "\(anilistCoverCDN)/bx180422-dRRQ8aeSAYum.jpg"), minutesRead: 1825)
    private static let series2: Series = .init(id: .init(sourceKey: "", mangaKey: "2"), title: "Tsumiki Ogami's Not-So-Ordinary Life", coverUrl: .init(string: "\(anilistCoverCDN)/bx169904-6gvkXMNpq66N.jpg"), minutesRead: 900)
    private static let series3: Series = .init(id: .init(sourceKey: "", mangaKey: "3"), title: "The Bugle Call", coverUrl: .init(string: "\(anilistCoverCDN)/bx153007-OvXOv4nRDmtL.jpg"), minutesRead: 281)
    private static let series4: Series = .init(id: .init(sourceKey: "", mangaKey: "4"), title: "Rent-a-Girlfriend", coverUrl: .init(string: "\(anilistCoverCDN)/bx99943-DX7nDMeqSTk3.png"), minutesRead: 194)
    private static let series5: Series = .init(id: .init(sourceKey: "", mangaKey: "5"), title: "Bus For Two", coverUrl: .init(string: "\(anilistCoverCDN)/bx201855-7dEgpKSZhWsH.jpg"), minutesRead: 14)
    private static let series6: Series = .init(id: .init(sourceKey: "", mangaKey: "6"), title: "One Piece", coverUrl: .init(string: "\(anilistCoverCDN)/bx30013-BeslEMqiPhlk.jpg"), minutesRead: 1)
    // swiftlint:enable line_length

    static let demo: YearInReviewSummary = {
        let series: [Series] = [series1, series2, series3, series4, series5]
        let monthlyMinutesRead = MonthData(
            january: 32,
            february: 0,
            march: 92,
            april: 2249,
            may: 18,
            june: 140,
            july: 259,
            august: 505,
            september: 900,
            october: 10,
            november: 1039,
            december: 0
        )
        let monthlySeries = Dictionary(uniqueKeysWithValues: Month.allCases.compactMap { month -> (Int, Series)? in
            let minutes = monthlyMinutesRead.value(for: month)
            guard minutes > 0 else { return nil }
            let top = series[(month.rawValue - 1) % series.count]
            return (month.rawValue, Series(id: top.id, title: top.title, coverUrl: top.coverUrl, minutesRead: minutes))
        })
        return .init(
            minutesRead: 14368,
            chaptersRead: 6832,
            longestStreak: 17,
            mostReadSeries: series,
            monthlyMinutesRead: monthlyMinutesRead,
            monthlyMostReadSeries: monthlySeries,
            mostActiveDay: .init(
                date: .now.addingTimeInterval(-60 * 60 * 24 * 3),
                minutesRead: 139,
                chaptersRead: 42,
                series: [series3, series5, series6]
            )
        )
    }()
}
#endif
