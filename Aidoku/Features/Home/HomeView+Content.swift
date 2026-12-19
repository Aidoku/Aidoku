//
//  HomeView+Content.swift
//  Aidoku
//
//  What the feed shows, in order.
//

import SwiftUI

extension HomeView {
    @ViewBuilder
    var content: some View {
        if feed.isLoading {
            skeleton
        } else {
            if options.showTrending && !heroItems.isEmpty {
                heroCarousel
                    .padding(.horizontal, 16)
            }
            if options.showContinueReading && !viewModel.continueReading.isEmpty {
                continueReadingSection
            }
            ForEach(visibleRails) { rail in
                railSection(rail)
            }
            if options.showChapterList && !viewModel.updates.isEmpty {
                latestSection()
            }
            if heroItems.isEmpty && visibleRails.isEmpty && viewModel.updates.isEmpty {
                emptyCard
            }
            browseFooter
        }
    }
}
