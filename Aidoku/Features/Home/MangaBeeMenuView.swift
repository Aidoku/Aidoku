//
//  MangaBeeMenuView.swift
//  Aidoku
//
//  The panel that replaces the old tab bar: library, history, downloads,
//  browse, search and settings.
//

import SwiftUI

enum MangaBeeMenuRoute {
    case search
    case browse
    case library
    case history
    case downloads
    case settings
}

struct MangaBeeMenuView: View {
    let onSelect: (MangaBeeMenuRoute) -> Void

    @ObservedObject var themeObserver: ThemeObserver = .shared
    @Environment(\.dismiss) var dismiss

    var theme: AidokuTheme { themeObserver.theme }
    var accent: Color { Color(uiColor: theme.accent) }
    var surface: Color { Color(uiColor: theme.surface) }
    var canvas: Color { Color(uiColor: theme.canvas) }

    struct Item: Identifiable {
        let route: MangaBeeMenuRoute
        let icon: String
        let title: String
        let detail: String

        var id: String { title }
    }

    var libraryItems: [Item] {
        [
            Item(
                route: .library,
                icon: "books.vertical.fill",
                title: NSLocalizedString("Library", comment: ""),
                detail: NSLocalizedString("Everything you follow", comment: "")
            ),
            Item(
                route: .history,
                icon: "clock.fill",
                title: NSLocalizedString("History", comment: ""),
                detail: NSLocalizedString("Pick up where you stopped", comment: "")
            ),
            Item(
                route: .downloads,
                icon: "arrow.down.circle.fill",
                title: NSLocalizedString("Downloads", comment: ""),
                detail: NSLocalizedString("Read offline", comment: "")
            )
        ]
    }

    var discoverItems: [Item] {
        [
            Item(
                route: .search,
                icon: "magnifyingglass",
                title: NSLocalizedString("Search", comment: ""),
                detail: NSLocalizedString("Manga, manhwa and manhua", comment: "")
            ),
            Item(
                route: .browse,
                icon: "square.grid.2x2.fill",
                title: NSLocalizedString("Browse sources", comment: ""),
                detail: NSLocalizedString("MangaDex, MangaFire and more", comment: "")
            )
        ]
    }

    var appItems: [Item] {
        [
            Item(
                route: .settings,
                icon: "gearshape.fill",
                title: NSLocalizedString("Settings", comment: ""),
                detail: NSLocalizedString("Reading, appearance, sources and tracking", comment: "")
            )
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                group(NSLocalizedString("Library", comment: ""), items: libraryItems)
                group(NSLocalizedString("Discover", comment: ""), items: discoverItems)
                group(NSLocalizedString("Aidoku", comment: ""), items: appItems)
                footer
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(canvas.ignoresSafeArea())
    }

    func group(_ title: String, items: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .heavy))
                .kerning(1)
                .foregroundColor(.secondary)
            VStack(spacing: 8) {
                ForEach(items) { item in
                    row(item)
                }
            }
        }
    }
}
