//
//  YearInReviewReadingTimePage.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

struct YearInReviewReadingTimePage: View {
    let summary: YearInReviewSummary
    let isRevealed: Bool

    private var usesDays: Bool { summary.minutesRead > 24 * 60 }
    private var hasPerfectStreak: Bool { summary.longestStreak >= YearInReviewConfiguration.dayCount }

    private static let daysFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day]
        formatter.unitsStyle = .full
        formatter.zeroFormattingBehavior = []
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 16) {
                Text(NSLocalizedString("TOTAL_READING_TIME"))
                    .font(.largeTitle.bold())
                VStack(alignment: .leading, spacing: 8) {
                    count(summary.minutesRead)
                        .font(.system(size: 80, weight: .bold, design: .rounded))
                        .foregroundStyle(.tint)
                        .minimumScaleFactor(0.4)
                        .lineLimit(1)
                    Text(NSLocalizedString(summary.minutesRead == 1 ? "MINUTE_READ" : "MINUTES_READ"))
                        .font(.title2.bold())
                }
            }
            VStack(spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    StatTile(label: usesDays ? NSLocalizedString("DAYS_TOTAL") : NSLocalizedString("HOURS_TOTAL")) {
                        count(summary.minutesRead) {
                            Text((Double($0) / (usesDays ? 1440 : 60)).formatted(.number.precision(.fractionLength(1))))
                        }
                    }
                    StatTile(label: NSLocalizedString(summary.chaptersRead == 1 ? "CHAPTER_READ" : "CHAPTERS_READ")) {
                        count(summary.chaptersRead)
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    let hasMinutesPerDay = summary.minutesRead > YearInReviewConfiguration.dayCount
                    if hasMinutesPerDay {
                        StatTile(label: NSLocalizedString("MINUTES_PER_DAY")) {
                            count(summary.minutesRead) {
                                Text((Double($0) / Double(YearInReviewConfiguration.dayCount)).formatted(.number.precision(.fractionLength(1))))
                            }
                        }
                    }
                    StatTile(label: NSLocalizedString("LONGEST_STREAK").lowercased(), isHighlighted: hasPerfectStreak, isSquare: hasMinutesPerDay) {
                        if hasPerfectStreak {
                            Text("PERFECT")
                        } else {
                            count(summary.longestStreak) { days in
                                Text(Self.daysFormatter.string(from: DateComponents(day: days)) ?? days.formatted())
                            }
                        }
                    }
                }
            }
        }
    }

    private func count(_ value: Int, format: @escaping (Int) -> Text = { Text($0.formatted()) }) -> some View {
        YearInReviewCount(value: value, isRevealed: isRevealed, format: format)
    }

    private struct StatTile<Value: View>: View {
        let label: String
        var isHighlighted = false
        var isSquare = true
        @ViewBuilder let value: Value

        var body: some View {
            VStack(alignment: .center, spacing: 6) {
                value
                    .font(.title.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(label)
                    .font(.subheadline)
                    .foregroundStyle(isHighlighted ? Color.black.opacity(0.7) : Color.secondary)
            }
            .foregroundStyle(isHighlighted ? Color.black : Color.primary)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .aspectRatio(isSquare ? 1 : 2, contentMode: .fit)
            .background(
                isHighlighted ? Color(red: 1, green: 0.82, blue: 0.35) : Color(uiColor: .secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 20)
            )
        }
    }
}
