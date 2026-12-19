//
//  HomeView.swift
//  Aidoku
//
//  The landing page: the MangaDex and MangaFire feed, in one place.
//

import AidokuRunner
import SwiftUI

extension Notification.Name {
    /// Posted when the home page asks for the search tab.
    static let homeOpenSearch = Notification.Name("Aidoku.homeOpenSearch")
}

struct HomeView: View {
    @StateObject var viewModel = ViewModel()
    @StateObject var feed = DiscoverFeed()
    @ObservedObject var themeObserver: ThemeObserver = .shared
    @ObservedObject var options = MangaBeeOptions.shared
    @EnvironmentObject var path: NavigationCoordinator

    @State var showMenu = false
    /// Which title the spotlight card is showing.
    @State var heroIndex = 0
    @State private var pendingRoute: MangaBeeMenuRoute?

    var theme: AidokuTheme { themeObserver.theme }
    var accent: Color { Color(uiColor: theme.accent) }
    var surface: Color { Color(uiColor: theme.surface) }
    var canvas: Color { Color(uiColor: theme.canvas) }

    var cardWidth: CGFloat { options.cardWidth }
    var cardHeight: CGFloat { options.cardHeight }

    /// The rows the settings page left turned on.
    var visibleRails: [FeedRail] {
        feed.rails.filter { rail in
            switch rail.id {
                case "trending":
                    return options.showTrending
                case "latest":
                    return options.showLatest
                case "new":
                    return options.showNewTitles
                default:
                    return true
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                content
            }
            .padding(.top, 6)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(canvas.ignoresSafeArea())
        .refreshable {
            await viewModel.reload()
            await feed.load()
        }
        .onAppear {
            setNavigationBarHidden(true)
            Task {
                await viewModel.loadIfNeeded()
                await feed.loadIfNeeded()
            }
        }
        .sheet(isPresented: $showMenu, onDismiss: openPendingRoute) {
            MangaBeeMenuView(onSelect: { route in
                pendingRoute = route
                showMenu = false
            })
        }
    }

    // MARK: Menu

    private func openPendingRoute() {
        guard let route = pendingRoute else { return }
        pendingRoute = nil
        open(route)
    }

    private func open(_ route: MangaBeeMenuRoute) {
        switch route {
            case .search:
                NotificationCenter.default.post(name: .homeOpenSearch, object: nil)
            case .browse:
                pushScreen(BrowseViewController())
            case .library:
                pushScreen(LibraryViewController())
            case .history:
                pushScreen(HistoryView())
            case .downloads:
                pushScreen(DownloadsView())
            case .settings:
                pushScreen(MangaBeeSettingsView())
        }
    }
}
