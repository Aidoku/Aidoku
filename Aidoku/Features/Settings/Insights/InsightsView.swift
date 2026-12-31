//
//  InsightsView.swift
//  Aidoku
//
//  Created by Skitty on 12/16/25.
//

import SwiftUI

struct InsightsView: View {
    @State private var data: InsightsData = .init()

    @ObservedObject private var recapManager = YearInReviewManager.shared
    @State private var showRecapSheet = false
    @State private var showRecapResetAlert = false
    @State private var isResettingRecap = false

    init(data: InsightsData? = nil) {
        _data = State(initialValue: data ?? .init())
    }

    var body: some View {
        GeometryReader { geometry in
            let horizontalPadding: CGFloat = 16
            ZStack {
                Color(uiColor: .systemGroupedBackground)
                    .ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) {
                        streaksContent

                        statsContent(width: max(0, geometry.size.width - horizontalPadding * 2))

#if !os(macOS) // TODO(macOS-port): Year in Review (UIKit vertical pager + share images)
                        if recapManager.hasAvailableSnapshot {
                            yearInReviewButton
                        }
#endif
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .navigationTitle(NSLocalizedString("INSIGHTS"))
#if !os(macOS)
        .fullScreenCover(isPresented: $showRecapSheet) {
            if let snapshot = recapManager.snapshot, let summary = snapshot.summary {
                YearInReviewView(summary: summary, timeZone: TimeZone(identifier: snapshot.timeZoneIdentifier) ?? .current)
            }
        }
#endif
        .alert(NSLocalizedString("RESET_YEAR_IN_REVIEW"), isPresented: $showRecapResetAlert) {
            Button(NSLocalizedString("CANCEL"), role: .cancel) {}
            Button(NSLocalizedString("RESET"), role: .destructive) {
                resetYearInReview()
            }
        } message: {
            Text(NSLocalizedString("RESET_YEAR_IN_REVIEW_TEXT"))
        }
        .task {
            await recapManager.refresh()
        }
        .task {
            guard data.currentStreak == 0 else { return }
            data = await .get()
        }
    }

    var streaksContent: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(NSLocalizedString("STREAKS"))
                .font(.system(size: 15).weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    InsightPlatterView {
                        Group {
                            if data.currentStreak > 1 {
                                VStack(spacing: 0) {
                                    Text(NSLocalizedString("CURRENT_STREAK"))
                                        .font(.system(size: 14))
                                    VStack(spacing: -5) {
                                        Text(data.currentStreak, format: .number.notation(.compactName))
                                            .font(.system(size: 38).weight(.bold))
                                        Text(NSLocalizedString("DAYS"))
                                            .font(.body.weight(.semibold))
                                            .multilineTextAlignment(.center)
                                    }
                                }
                            } else {
                                VStack(spacing: 4) {
                                    Text(NSLocalizedString("NO_CURRENT_STREAK"))
                                        .font(.headline)
                                    Text(NSLocalizedString("NO_CURRENT_STREAK_TEXT"))
                                        .font(.subheadline)
                                        .multilineTextAlignment(.center)
                                }
                            }
                        }
                        .padding(12)
                        .frame(height: 110)
                        .frame(maxWidth: .infinity)
                    }

                    if data.longestStreak > data.currentStreak && data.longestStreak > 1 {
                        InsightPlatterView {
                            VStack(spacing: 0) {
                                Text(NSLocalizedString("LONGEST_STREAK"))
                                    .font(.system(size: 14))
                                VStack(spacing: -5) {
                                    Text(data.longestStreak, format: .number.notation(.compactName))
                                        .font(.system(size: 38).weight(.bold))
                                    Text(NSLocalizedString("DAYS"))
                                        .font(.body.weight(.semibold))
                                        .multilineTextAlignment(.center)
                                }
                            }
                            .padding(12)
                            .frame(height: 110)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }

                InsightPlatterView {
                    HStack(spacing: 0) {
                        LinearGradient(
                            gradient: Gradient(
                                colors: [
                                    Color(UIColor.secondarySystemGroupedBackground),
                                    Color(UIColor.secondarySystemGroupedBackground).opacity(0)
                                ]
                            ),
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .flipsForRightToLeftLayoutDirection(true)
                        .frame(width: 12)
                        .zIndex(1)

                        HeatmapView(data: data.heatmapData)
                            .padding(.vertical, 12)
                            .zIndex(0)

                        LinearGradient(
                            gradient: Gradient(
                                colors: [
                                    Color(UIColor.secondarySystemGroupedBackground).opacity(0),
                                    Color(UIColor.secondarySystemGroupedBackground)
                                ]
                            ),
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .flipsForRightToLeftLayoutDirection(true)
                        .frame(width: 12)
                        .zIndex(1)
                    }
                }
            }
        }
    }

    private func statsContent(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(NSLocalizedString("STATS"))
                .font(.system(size: 15).weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            StatsGridView(
                chartLabel: NSLocalizedString("CHAPTER_PLURAL"),
                chartSingularLabel: NSLocalizedString("CHAPTER_SINGULAR"),
                chartData: data.chartData,
                items: data.statsData,
                availableWidth: width
            )
        }
    }

#if !os(macOS)
    var yearInReviewButton: some View {
        InsightPlatterView {
            Button {
                guard recapManager.isAvailable, !showRecapResetAlert else { return }
                showRecapSheet = true
            } label: {
                YearInReviewOpenCell.InnerContent(isEmpty: recapManager.summary == nil)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(YearInReviewOpenCell.HighlightButtonStyle())
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 5)
                    .onEnded { _ in showRecapResetAlert = true }
            )
            .disabled(isResettingRecap)
        }
        .foregroundStyle(.primary)
    }
#endif

    private func resetYearInReview() {
        guard !isResettingRecap else { return }
        isResettingRecap = true
        Task { @MainActor in
            defer { isResettingRecap = false }
            await recapManager.clear()
        }
    }
}

#Preview {
    PlatformNavigationStack {
        InsightsView(data: .demoData)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {} label: {
                        Image(systemName: "chevron.left")
                    }
                }
            }
    }
}
