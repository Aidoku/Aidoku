//
//  YearInReviewActiveDayPage.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

struct YearInReviewActiveDayPage: View {
    let day: YearInReviewSummary.Day
    let isRevealed: Bool

    @Environment(\.timeZone) private var timeZone

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(NSLocalizedString("MOST_ACTIVE_DAY"))
                .font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 8) {
                Text(day.date, format: Date.FormatStyle(timeZone: timeZone).month(.wide).day())
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.primary.opacity(0.8))
                YearInReviewCount(value: day.minutesRead, isRevealed: isRevealed) {
                    Text(
                        $0 == 1
                            ? NSLocalizedString("1_MINUTE_READ")
                            : String(format: NSLocalizedString("%@_MINUTES_READ"), $0.formatted())
                    )
                }
                .font(.title2.bold())
            }
            if !day.series.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(NSLocalizedString("SERIES_READ"))
                        .font(.headline)
                    SeriesList(series: day.series)
                }
            }
        }
    }

    private struct SeriesList: View {
        let series: [YearInReviewSummary.Series]

        @State private var showsAllSeries = false

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(series.prefix(3), id: \.id) { item in
                    SeriesRow(series: item, isHighlighted: item.id == series.first?.id)
                }
                if series.count > 3 {
                    Button {
                        showsAllSeries = true
                    } label: {
                        HStack(spacing: 6) {
                            Text(String(format: NSLocalizedString("VIEW_ALL_%@_SERIES"), series.count.formatted()))
                            Image(systemName: "chevron.forward")
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(isPresented: $showsAllSeries) {
                AllSeriesView(series: series)
            }
        }
    }

    private struct AllSeriesView: View {
        let series: [YearInReviewSummary.Series]

        @Environment(\.dismiss) private var dismiss

        var body: some View {
            PlatformNavigationStack {
                List(series, id: \.id) { item in
                    SeriesRow(series: item)
                        .padding(.vertical, 4)
                }
                .listStyle(.plain)
                .navigationTitle(NSLocalizedString("SERIES_READ"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        CloseButton(action: dismiss.callAsFunction)
                    }
                }
            }
        }
    }

    private struct SeriesRow: View {
        let series: YearInReviewSummary.Series
        var isHighlighted = false

        var body: some View {
            HStack(spacing: 12) {
                YearInReviewCover(
                    series: series,
                    width: isHighlighted ? 80 : 48,
                    height: isHighlighted ? 112 : 68
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(series.title)
                        .font(isHighlighted ? .title3.bold() : .headline)
                        .lineLimit(isHighlighted ? 3 : 2)
                        .multilineTextAlignment(.leading)
                    Text(
                        series.minutesRead == 1
                            ? NSLocalizedString("1_MINUTE_READ")
                            : String(format: NSLocalizedString("%@_MINUTES_READ"), series.minutesRead.formatted())
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
        }
    }
}
