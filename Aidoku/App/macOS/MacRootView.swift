//
//  MacRootView.swift
//  Aidoku (macOS)
//
//  Root window content for the native macOS app. NavigationSplitView gives a
//  sidebar + detail layout in wide windows and collapses the sidebar in narrow
//  (portrait-shaped) windows. Each section keeps its own navigation stack.
//

#if os(macOS)
import SwiftUI

enum MacSection: String, CaseIterable, Identifiable {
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
            case .library: "books.vertical"
            case .browse: "globe"
            case .history: "clock"
            case .search: "magnifyingglass"
            case .settings: "gear"
        }
    }

    /// Cmd-1…Cmd-5 switch sections.
    var shortcut: KeyEquivalent {
        KeyEquivalent(Character("\((MacSection.allCases.firstIndex(of: self) ?? 0) + 1)"))
    }
}

struct MacRootView: View {
    @EnvironmentObject private var appDelegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    @SceneStorage("Mac.selectedSection") private var storedSection: MacSection = .library
    @State private var selection: MacSection? = .library
    /// Overrides the restored section (used by the DEBUG snapshot harness).
    var initialSection: MacSection?
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    /// True while the window is too narrow for sidebar + content (portrait-like).
    @State private var isCompactWidth = false

    /// Below this window width the sidebar is collapsed so content gets the full width.
    static let compactWidthThreshold: CGFloat = 720
    @State private var coordinators: [MacSection: NavigationCoordinator] = Dictionary(
        uniqueKeysWithValues: MacSection.allCases.map { ($0, NavigationCoordinator()) }
    )

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(MacSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.systemImage)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 190, max: 260)
        } detail: {
            detail(for: selection ?? .library)
                .id(selection ?? .library)
        }
        .navigationSplitViewStyle(.balanced)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width < Self.compactWidthThreshold
        } action: { isCompact in
            guard isCompact != isCompactWidth else { return }
            isCompactWidth = isCompact
            // collapse in narrow windows, restore the sidebar when widened again;
            // the toolbar toggle still lets the user override either way
            withAnimation {
                columnVisibility = isCompact ? .detailOnly : .automatic
            }
        }
        .onChange(of: appDelegate.pendingReaderWindow) { _, id in
            guard let id else { return }
            openWindow(id: MacReaderWindow.sceneID, value: id)
            appDelegate.pendingReaderWindow = nil
        }
        .overlay {
            if appDelegate.isLoadingIndicatorShown {
                loadingOverlay
            }
        }
        .background { sectionShortcuts }
        .onAppear {
            selection = initialSection ?? storedSection
            updateActiveCoordinator()
        }
        .onChange(of: selection) { _, newValue in
            if let newValue { storedSection = newValue }
            updateActiveCoordinator()
        }
        .onChange(of: appDelegate.requestedSection) { _, requested in
            guard let requested, let section = MacSection(rawValue: requested) else { return }
            selection = section
            appDelegate.requestedSection = nil
        }
    }

    @ViewBuilder
    private func detail(for section: MacSection) -> some View {
        let coordinator = coordinators[section] ?? NavigationCoordinator()
        CoordinatedNavigationStack(coordinator: coordinator) {
            switch section {
                case .library:
                    MacLibraryView()
                case .browse:
                    MacBrowseView()
                case .search:
                    MacSearchView()
                default:
                    // TODO(macOS-port): remaining sections are ported in later stages.
                    ContentUnavailableView(
                        section.title,
                        systemImage: section.systemImage,
                        description: Text(NSLocalizedString("MAC_NOT_YET_AVAILABLE"))
                    )
                    .navigationTitle(section.title)
            }
        }
    }

    private func updateActiveCoordinator() {
        appDelegate.activeCoordinator = coordinators[selection ?? .library]
    }

    /// Hidden buttons providing Cmd-1…Cmd-5 section shortcuts.
    private var sectionShortcuts: some View {
        ZStack {
            ForEach(MacSection.allCases) { section in
                Button(section.title) { selection = section }
                    .keyboardShortcut(section.shortcut, modifiers: .command)
            }
        }
        .opacity(0)
        .accessibilityHidden(true)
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
