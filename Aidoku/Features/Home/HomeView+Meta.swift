//
//  HomeView+Meta.swift
//  Aidoku
//
//  Metadata under a cover, and the actions the feed runs.
//

import AidokuRunner
import SwiftUI
import UIKit

extension HomeView {
    func metaRow(chapter: String?, time: String?, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            if let chapter = displayable(chapter) {
                Image(systemName: "book.closed")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)
                Text(chapter)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            if let time = displayable(time) {
                Text(time)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: width)
    }

    func percentBadge(_ progress: Double) -> some View {
        Text("\(Int((min(1, max(0, progress)) * 100).rounded()))%")
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.black.opacity(0.7)))
            .padding(8)
    }

    // MARK: Navigation

    /// The feed draws its own header, so other screens borrow the bar only while they are open.
    func setNavigationBarHidden(_ hidden: Bool) {
        path.navigationController?.setNavigationBarHidden(hidden, animated: false)
    }

    func pushScreen(_ viewController: UIViewController) {
        setNavigationBarHidden(false)
        path.push(viewController)
    }

    func pushScreen<V: View>(_ view: V) {
        setNavigationBarHidden(false)
        path.push(view)
    }

    // MARK: Actions

    func open(_ item: HomeItem) {
        let manga = AidokuRunner.Manga(
            sourceKey: item.mangaId.sourceKey,
            key: item.mangaId.mangaKey,
            title: item.title
        )
        pushScreen(MangaViewController(manga: manga, parent: path.rootViewController))
    }

    func open(_ item: FeedItem) {
        let manga = AidokuRunner.Manga(
            sourceKey: item.mangaId.sourceKey,
            key: item.mangaId.mangaKey,
            title: item.title
        )
        pushScreen(MangaViewController(manga: manga, parent: path.rootViewController))
    }

    func open(rail: FeedRail) {
        guard let source = rail.source, let listing = rail.listing else { return }
        pushScreen(SourceListingViewController(source: source, listing: listing))
    }

    /// Opens the reading history on top of the feed.
    func showHistory() {
        pushScreen(HistoryView())
    }
}
