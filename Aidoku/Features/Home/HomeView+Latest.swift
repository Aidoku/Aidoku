//
//  HomeView+Latest.swift
//  Aidoku
//
//  The new chapters list, drawn the way MangaDex lists them, and the card that
//  ends the page.
//

import SwiftUI

extension HomeView {
    func latestSection() -> some View {
        let items = Array(viewModel.updates.prefix(8))
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(NSLocalizedString("Latest Updates", comment: ""), showsAll: true) {
                pushScreen(HistoryView())
            }
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button {
                        open(item)
                    } label: {
                        latestRow(item)
                    }
                    .buttonStyle(.plain)
                    if item.id != items.last?.id {
                        Divider()
                            .padding(.leading, 76)
                    }
                }
            }
            .background(surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(uiColor: .quaternarySystemFill), lineWidth: 1)
            )
            .padding(.horizontal, 16)
        }
    }

    func latestRow(_ item: HomeItem) -> some View {
        HStack(spacing: 12) {
            MangaCoverView(
                source: item.source,
                coverImage: item.cover,
                width: 52,
                height: 72
            )
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let chapter = displayable(item.subtitle) {
                    Text(chapter)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(accent)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                HStack(spacing: 6) {
                    if let sourceName = displayable(item.sourceName) {
                        Text(sourceName.uppercased())
                            .font(.system(size: 9, weight: .heavy))
                            .kerning(0.4)
                            .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 0)
                    if let time = displayable(item.time) {
                        Text(time)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}
