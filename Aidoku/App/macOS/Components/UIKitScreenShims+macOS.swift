//
//  UIKitScreenShims+macOS.swift
//  Aidoku (macOS)
//
//  SwiftUI stand-ins that carry the names and initializers of iOS screen controllers, so
//  shared SwiftUI code that pushes them (`path.push(MangaViewController(...))`) compiles
//  unchanged on macOS. The macOS NavigationCoordinator pushes any SwiftUI view.
//

#if os(macOS)
import AidokuRunner
import AppKit
import SwiftUI

/// macOS stand-in for the iOS `MangaViewController` (a UIHostingController<MangaView>).
struct MangaViewController: View {
    private let source: AidokuRunner.Source?
    private let manga: AidokuRunner.Manga
    private let chapterKey: String?
    private let openAction: MangaView.OpenAction?

    @EnvironmentObject private var path: NavigationCoordinator

    init(
        source: AidokuRunner.Source? = nil,
        manga: MangaInfo,
        parent: NSViewController?,
        chapterKey: String? = nil,
        openAction: MangaView.OpenAction? = nil
    ) {
        self.init(
            source: source,
            manga: manga.toManga().toNew(),
            parent: parent,
            chapterKey: chapterKey,
            openAction: openAction
        )
    }

    init(
        source: AidokuRunner.Source? = nil,
        manga: AidokuRunner.Manga,
        parent: NSViewController?,
        chapterKey: String? = nil,
        openAction: MangaView.OpenAction? = nil,
        mangaInfo: MangaInfo? = nil
    ) {
        self.source = source
        self.manga = manga
        self.chapterKey = chapterKey
        self.openAction = openAction
    }

    var body: some View {
        MangaView(source: source, manga: manga, path: path, chapterKey: chapterKey, openAction: openAction)
    }
}

/// macOS stand-in for the iOS `SourceListingViewController` (a paged manga list for a listing).
struct SourceListingViewController: View {
    private let source: AidokuRunner.Source
    private let listing: AidokuRunner.Listing

    init(source: AidokuRunner.Source, listing: AidokuRunner.Listing) {
        self.source = source
        self.listing = listing
    }

    var body: some View {
        MacMangaListView(source: source, title: listing.name) { [source, listing] page in
            try await source.getMangaList(listing: listing, page: page)
        }
    }
}

/// Grid metrics from the iOS `OldMangaCollectionViewController`, used by shared SwiftUI grids.
enum OldMangaCollectionViewController {
    static let itemSpacing: CGFloat = 12

    static func getGridItemsPerRow(
        containerWidth: CGFloat,
        isLandscape: Bool,
        layout: AppearanceSettings.Layout
    ) -> Int {
        switch layout {
            case .standard:
                return max(1, Int(floor(containerWidth / 180)))
            case .compact:
                return max(1, Int(floor(containerWidth / 150)))
            case .custom:
                return isLandscape
                    ? AppSettings.appearance.customLandscapeRows.get()
                    : AppSettings.appearance.customPortraitRows.get()
        }
    }

    /// macOS has no orientation: a window wider than tall counts as landscape.
    @MainActor
    static var isLandscapeWindow: Bool {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return true }
        return window.frame.width > window.frame.height
    }
}
#endif
