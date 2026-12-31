//
//  MacRootView.swift
//  Aidoku (macOS)
//
//  Root window content for the native macOS app. Uses NavigationSplitView so the
//  sidebar collapses automatically in narrow (portrait-shaped) windows.
//

#if os(macOS)
import SwiftUI

struct MacRootView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case library, browse, history, search, settings

        var id: String { rawValue }

        var title: String {
            switch self {
                case .library: NSLocalizedString("LIBRARY")
                case .browse: NSLocalizedString("BROWSE")
                case .history: NSLocalizedString("HISTORY")
                case .search: NSLocalizedString("SEARCH")
                case .settings: NSLocalizedString("SETTINGS")
            }
        }

        var systemImage: String {
            switch self {
                case .library: "books.vertical.fill"
                case .browse: "globe"
                case .history: "clock.fill"
                case .search: "magnifyingglass"
                case .settings: "gear"
            }
        }
    }

    @EnvironmentObject private var appDelegate: AppDelegate
    @State private var selection: Tab? = .library

    var body: some View {
        NavigationSplitView {
            List(Tab.allCases, selection: $selection) { tab in
                Label(tab.title, systemImage: tab.systemImage)
                    .tag(tab)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 200)
        } detail: {
            // TODO(macOS-port): port the feature screens (currently UIKit-only on iOS).
            ContentUnavailableView(
                selection?.title ?? "Aidoku",
                systemImage: selection?.systemImage ?? "book",
                description: Text("Not yet available on macOS.")
            )
        }
        .overlay {
            if appDelegate.isLoadingIndicatorShown {
                loadingOverlay
            }
        }
    }

    private var loadingOverlay: some View {
        VStack(spacing: 12) {
            switch appDelegate.loadingStyle {
                case .indefinite:
                    ProgressView()
                case .progress:
                    ProgressView(value: Double(appDelegate.indicatorProgress))
                        .frame(width: 200)
            }
            Text(appDelegate.loadingMessage)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.15))
    }
}
#endif
