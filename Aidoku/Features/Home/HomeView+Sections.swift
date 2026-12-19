//
//  HomeView+Sections.swift
//  Aidoku
//
//  The reading rows and the loading placeholders.
//

import SwiftUI

extension HomeView {
    var continueReadingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(NSLocalizedString("Continue Reading", comment: ""), showsAll: true) {
                showHistory()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(viewModel.continueReading) { item in
                        Button {
                            open(item)
                        } label: {
                            readingCard(item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    var newChaptersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(NSLocalizedString("New Chapters", comment: ""), showsAll: true) {
                pushScreen(HistoryView())
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(viewModel.updates.prefix(12)) { item in
                        Button {
                            open(item)
                        } label: {
                            updateCard(item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(NSLocalizedString("This page fills up with manga from your sources.", comment: ""))
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.primary)
            Text(NSLocalizedString("Add MangaDex or MangaFire to see trending titles, latest updates and new releases here.", comment: ""))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                pushScreen(BrowseViewController())
            } label: {
                Text(NSLocalizedString("Add a source", comment: ""))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(accent))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
    }

    var skeleton: some View {
        VStack(alignment: .leading, spacing: 26) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(surface)
                .frame(height: 170)
                .padding(.horizontal, 16)
            ForEach(0..<2, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(surface)
                        .frame(width: 130, height: 18)
                        .padding(.horizontal, 16)
                    HStack(spacing: 14) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 8)
                                .fill(surface)
                                .frame(width: cardWidth, height: cardHeight)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .shimmering()
    }
}
