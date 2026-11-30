//
//  YearInReviewPage.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import Foundation

enum YearInReviewPage: Int, CaseIterable {
    case intro
    case minutes
    case series
    case monthlyReading
    case activeDay
    case share

    func coverURL(in summary: YearInReviewSummary) -> URL? {
        switch self {
            case .series: summary.mostReadSeries.first(where: { $0.coverUrl != nil })?.coverUrl
            case .activeDay: summary.mostActiveDayCoverUrl
            default: nil
        }
    }

    var hasBackground: Bool {
        switch self {
            case .series, .activeDay: true
            default: false
        }
    }
}
