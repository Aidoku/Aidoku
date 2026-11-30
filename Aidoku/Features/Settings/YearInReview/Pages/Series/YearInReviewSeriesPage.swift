//
//  YearInReviewSeriesPage.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

struct YearInReviewSeriesPage: View {
    let series: [YearInReviewSummary.Series]
    let isRevealed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(NSLocalizedString("MOST_READ_SERIES"))
                .font(.largeTitle.bold())
            VStack(spacing: 16) {
                ForEach(Array(series.enumerated()), id: \.element.id) { index, item in
                    SeriesRow(
                        series: item,
                        rank: index + 1,
                        maximum: series.first?.minutesRead ?? 0,
                        isRevealed: isRevealed,
                    )
                }
            }
        }
    }

    private struct SeriesRow: View {
        let series: YearInReviewSummary.Series
        let rank: Int
        let maximum: Int
        let isRevealed: Bool

        private var isTopSeries: Bool { rank == 1 }

        private static let minutesFormatter: DateComponentsFormatter = {
            let formatter = DateComponentsFormatter()
            formatter.allowedUnits = [.minute]
            formatter.unitsStyle = .full
            formatter.zeroFormattingBehavior = []
            return formatter
        }()

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    Text(rank.formatted())
                        .font(.title2.bold())
                        .frame(width: 24)
                    YearInReviewCover(series: series, width: isTopSeries ? 96 : 40, height: isTopSeries ? 136 : 56)
                    VStack(alignment: .leading, spacing: 4) {
                        if isTopSeries {
                            Text(NSLocalizedString("TOP_SERIES"))
                                .font(.caption.weight(.semibold))
                        }
                        Text(series.title)
                            .font(isTopSeries ? .title2.bold() : .headline)
                            .lineLimit(isTopSeries ? 3 : 1)
                        YearInReviewCount(value: series.minutesRead, isRevealed: isRevealed) {
                            Text(Self.minutesFormatter.string(from: DateComponents(minute: $0)) ?? $0.formatted())
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                YearInReviewBar(
                    fraction: maximum > 0 ? Double(series.minutesRead) / Double(maximum) : 0,
                    color: .primary,
                    isRevealed: isRevealed
                )
                .opacity(isTopSeries ? 1 : 0.65)
            }
        }
    }
}
