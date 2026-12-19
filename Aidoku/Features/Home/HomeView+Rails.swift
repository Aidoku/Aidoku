//
//  HomeView+Rails.swift
//  Aidoku
//
//  The rows of manga pulled from the sources, in MangaFire's card layout.
//

import SwiftUI

extension HomeView {
    func railSection(_ rail: FeedRail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(railTitle(rail), showsAll: rail.listing != nil) {
                open(rail: rail)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(rail.items) { item in
                        Button {
                            open(item)
                        } label: {
                            railCard(item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    func railCard(_ item: FeedItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            MangaCoverView(
                source: item.source,
                coverImage: item.cover,
                width: cardWidth,
                height: cardHeight
            )
            .overlay(alignment: .bottomLeading) {
                if let rank = item.rank {
                    Text("\(rank)")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                        .shadow(color: .black.opacity(0.65), radius: 5, x: 0, y: 2)
                        .padding(.leading, 8)
                        .padding(.bottom, 2)
                }
            }
            .overlay(alignment: .topLeading) {
                if let sourceName = displayable(item.sourceName), item.rank == nil {
                    Text(sourceName.uppercased())
                        .font(.system(size: 8, weight: .heavy))
                        .kerning(0.3)
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.62)))
                        .padding(6)
                }
            }
            .padding(.bottom, 1)
            if let subtitle = displayable(item.subtitle) {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .frame(width: cardWidth, alignment: .leading)
            }
            Text(item.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(accent)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(width: cardWidth, alignment: .leading)
        }
        .frame(width: cardWidth, alignment: .leading)
    }

    /// Hides the placeholder values some sources send back, like "Unknown".
    func displayable(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        if text.caseInsensitiveCompare("unknown") == .orderedSame {
            return nil
        }
        return text
    }
}
