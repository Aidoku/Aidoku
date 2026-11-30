//
//  YearInReviewPageView.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

struct YearInReviewPageView: View {
    let page: YearInReviewPage
    let summary: YearInReviewSummary
    let isActive: Bool
    let isRevealed: Bool
    let showsHeader: Bool
    let headerUsesLightText: Bool
    let navigationBarFrame: CGRect

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if page == .share {
                    // share page has a scroll view that we want to extend past bounds instead of being trimmed
                    pageContent
                        .modifier(PageAnimationEffect(isVisible: isRevealed))
                } else {
                    YearInReviewFittedContent {
                        pageContent
                            .frame(maxWidth: 560, alignment: .leading)
                            .modifier(PageAnimationEffect(isVisible: isRevealed))
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if page != .share {
                YearInReviewPageFooter(
                    isIntro: page == .intro,
                    isActive: isActive,
                    isRevealed: isRevealed,
                    usesLightText: page.coverURL(in: summary) != nil
                )
            }
        }
        .padding(.top, 56)
        .background {
            if let coverURL = page.coverURL(in: summary) {
                YearInReviewCoverBackground(coverUrl: coverURL, isActive: isActive)
            } else {
                Color(uiColor: .systemBackground)
            }
        }
        .overlay(alignment: .topLeading) {
            if showsHeader && !navigationBarFrame.isEmpty {
                YearInReviewHeader(usesLightText: headerUsesLightText)
                    .frame(width: navigationBarFrame.width, alignment: .leading)
                    .position(x: navigationBarFrame.midX, y: navigationBarFrame.midY)
            }
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
            case .intro:
                YearInReviewIntroPage()
            case .minutes:
                YearInReviewReadingTimePage(summary: summary, isRevealed: isRevealed)
            case .series:
                YearInReviewSeriesPage(series: summary.mostReadSeries, isRevealed: isRevealed)
            case .monthlyReading:
                YearInReviewMonthlyReadingPage(data: summary.monthlyMinutesRead, isRevealed: isRevealed)
            case .activeDay:
                YearInReviewActiveDayPage(day: summary.mostActiveDay, isRevealed: isRevealed)
            case .share:
                YearInReviewSharePage(summary: summary)
        }
    }

    // slide up and fade in effect when showing pages for the first time
    private struct PageAnimationEffect: ViewModifier {
        let isVisible: Bool

        @State private var progress: Double

        init(isVisible: Bool) {
            self.isVisible = isVisible
            _progress = State(initialValue: isVisible ? 1 : 0)
        }

        func body(content: Content) -> some View {
            content
                .opacity(progress)
                .offset(y: 24 * (1 - progress))
                .task(id: isVisible) {
                    guard isVisible else {
                        progress = 0
                        return
                    }
                    guard progress < 1 else {
                        progress = 1
                        return
                    }
                    await YearInReviewAnimation.animate(duration: 0.45) {
                        progress = $0
                    }
                }
        }
    }
}
