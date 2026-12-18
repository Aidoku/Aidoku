//
//  HomeView+Hero.swift
//  Aidoku
//
//  The spotlight at the top of the feed, drawn the way MangaDex draws its
//  "popular new titles" card: a cover, the title beside it, and a counter with
//  arrows underneath.
//

import SwiftUI

extension HomeView {
    /// The titles the spotlight steps through: the first spot of the feed, then the
    /// rest of the top row.
    var heroItems: [FeedItem] {
        var items: [FeedItem] = []
        if let spotlight = feed.spotlight {
            items.append(spotlight)
        }
        for item in feed.rails.first?.items ?? [] where !items.contains(where: { $0.id == item.id }) {
            items.append(item)
        }
        return Array(items.prefix(10))
    }

    var heroCarousel: some View {
        let items = heroItems
        let index = items.isEmpty ? 0 : min(max(heroIndex, 0), items.count - 1)
        return VStack(spacing: 10) {
            if items.indices.contains(index) {
                heroCard(items[index])
            }
            if items.count > 1 {
                HStack(spacing: 0) {
                    arrowButton("chevron.left") {
                        step(-1, count: items.count)
                    }
                    Spacer(minLength: 0)
                    Text("\(index + 1)/\(items.count)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    arrowButton("chevron.right") {
                        step(1, count: items.count)
                    }
                }
                .padding(.horizontal, 2)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard abs(value.translation.width) > 40, items.count > 1 else { return }
                    step(value.translation.width < 0 ? 1 : -1, count: items.count)
                }
        )
    }

    func heroCard(_ item: FeedItem) -> some View {
        HStack(alignment: .top, spacing: 14) {
            MangaCoverView(
                source: item.source,
                coverImage: item.cover,
                width: 104,
                height: 146
            )
            VStack(alignment: .leading, spacing: 7) {
                Text(item.title)
                    .font(.system(size: 19, weight: .heavy))
                    .foregroundColor(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = displayable(item.subtitle) {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium).italic())
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                if let sourceName = displayable(item.sourceName) {
                    Text(sourceName.uppercased())
                        .font(.system(size: 9, weight: .heavy))
                        .kerning(0.6)
                        .foregroundColor(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(accent.opacity(0.14)))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    open(item)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(NSLocalizedString("Read now", comment: ""))
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(accent))
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(height: 170, alignment: .top)
        .background(surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(uiColor: .quaternarySystemFill), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            open(item)
        }
    }

    func arrowButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.primary)
                .frame(width: 30, height: 30)
                .background(surface)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color(uiColor: .quaternarySystemFill), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    func step(_ delta: Int, count: Int) {
        guard count > 0 else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            heroIndex = (heroIndex + delta + count) % count
        }
    }
}
