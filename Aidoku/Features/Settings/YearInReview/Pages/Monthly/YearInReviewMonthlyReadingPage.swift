//
//  YearInReviewMonthlyReadingPage.swift
//  Aidoku
//
//  Created by skitty on 11/28/26.
//

import SwiftUI

struct YearInReviewMonthlyReadingPage: View {
    let data: MonthData
    let isRevealed: Bool

    @Environment(\.locale) private var locale

    private static let months = Month.allCases.filter { $0 != .december }

    private var monthNames: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar.shortMonthSymbols
    }

    var body: some View {
        let maximum = Self.months.map { data.value(for: $0) }.max() ?? 0

        VStack(alignment: .leading, spacing: 24) {
            Text(NSLocalizedString("MONTHLY_READING_TIME"))
                .font(.largeTitle.bold())
            VStack(spacing: 16) {
                ForEach(Self.months, id: \.rawValue) { month in
                    let minutes = max(0, data.value(for: month))
                    HStack(spacing: 12) {
                        Text(verbatim: monthNames[month.rawValue - 1])
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .leading)
                        YearInReviewBar(
                            fraction: maximum > 0 ? Double(minutes) / Double(maximum) : 0,
                            color: .accentColor,
                            isRevealed: isRevealed,
                            height: 24,
                            labelWidth: 48
                        ) {
                            YearInReviewCount(value: minutes, isRevealed: isRevealed) { value in
                                let usesHours = minutes >= 60
                                let duration = Measurement(
                                    value: Double(usesHours ? value / 60 : value),
                                    unit: usesHours ? UnitDuration.hours : .minutes
                                )
                                return Text(duration, format: .measurement(width: .narrow, usage: .asProvided))
                            }
                            .font(.subheadline.monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        }
                    }
                }
            }
        }
    }
}
