//
//  MacSourceView.swift
//  Aidoku (macOS)
//
//  SwiftUI replacement for NewSourceViewController on macOS. Hosts the shared source
//  SwiftUI views: ListingsHeaderView + SourceHomeContentView for browsing, and
//  SearchFilterHeaderView / FilterListSheetView + SourceSearchViewModel for search.
//  Enabled filters persist under the same "<source>.filters" key as iOS.
//

#if os(macOS)
import AidokuRunner
import SwiftUI

struct MacSourceView: View {
    let source: AidokuRunner.Source
    /// Hide listings/home and only show search (e.g. search-only sources, or from global search).
    private let onlySearch: Bool

    @EnvironmentObject private var path: NavigationCoordinator
    @StateObject private var searchModel: SourceSearchViewModel
    @StateObject private var settingsCoordinator = NavigationCoordinator(rootViewController: nil)

    @State private var listings: [AidokuRunner.Listing] = []
    @State private var headerListingSelection = 0
    @State private var searchText: String
    @State private var filters: [AidokuRunner.Filter]?
    @State private var enabledFilters: [FilterValue]
    @State private var filtersEmpty = false
    @State private var showFilters = false
    @State private var showFilterSheet = false
    @State private var showSettings = false
    @State private var showInvalidURL = false

    init(source: AidokuRunner.Source, onlySearch: Bool? = nil, searchQuery: String? = nil) {
        self.source = source
        self.onlySearch = onlySearch ?? source.onlySearch
        self._searchModel = StateObject(wrappedValue: SourceSearchViewModel(source: source))
        self._searchText = State(initialValue: searchQuery ?? "")
        let stored: Data? = SettingsStore.shared.get(key: "\(source.key).filters")
        let enabled = stored.flatMap { try? JSONDecoder().decode([FilterValue].self, from: $0) } ?? []
        self._enabledFilters = State(initialValue: enabled)
    }

    /// Search results replace the home/listings while searching or filtering.
    private var isSearching: Bool {
        onlySearch || showFilters || !searchText.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if isSearching {
                if !filtersEmpty {
                    SearchFilterHeaderView(
                        source: source,
                        filters: $filters,
                        search: $searchText,
                        enabledFilters: $enabledFilters,
                        filtersEmpty: $filtersEmpty
                    ) {
                        showFilterSheet = true
                    }
                    .padding(.vertical, 8)
                }
                searchResults
            } else {
                ListingsHeaderView(
                    source: source,
                    listings: $listings,
                    selectedListing: $headerListingSelection
                )
                .padding(.vertical, 6)
                SourceHomeContentView(
                    source: source,
                    path: path,
                    listings: $listings,
                    headerListingSelection: $headerListingSelection
                )
            }
        }
        .navigationTitle(source.name)
        .searchable(text: $searchText, prompt: NSLocalizedString("SEARCH"))
        .onSubmit(of: .search) {
            searchModel.loadManga(searchText: searchText, filters: enabledFilters, force: true)
        }
        .onChange(of: searchText) { _, text in
            searchModel.loadManga(searchText: text, filters: enabledFilters, delay: true)
        }
        .onChange(of: enabledFilters) { _, filters in
            saveEnabledFilters(filters)
            searchModel.loadManga(searchText: searchText, filters: filters, force: true)
        }
        .toolbar { toolbarContent }
        .sheet(isPresented: $showFilterSheet) {
            FilterListSheetView(
                sourceKey: source.key,
                filters: filters ?? [],
                search: $searchText,
                enabledFilters: $enabledFilters
            )
            .frame(minWidth: 420, idealWidth: 520, minHeight: 480, idealHeight: 640)
        }
        .sheet(isPresented: $showSettings) {
            CoordinatedNavigationStack(coordinator: settingsCoordinator) {
                SourceSettingsView(source: source)
            }
            .frame(minWidth: 460, idealWidth: 560, minHeight: 480, idealHeight: 680)
        }
        .alert(NSLocalizedString("INVALID_URL"), isPresented: $showInvalidURL) {
            Button(NSLocalizedString("OK"), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("INVALID_URL_TEXT"))
        }
        .onReceive(NotificationCenter.default.publisher(for: .init("refresh-content"))) { _ in
            if isSearching {
                searchModel.loadManga(searchText: searchText, filters: enabledFilters, force: true)
            }
        }
    }

    // MARK: Search

    @ViewBuilder
    private var searchResults: some View {
        if let error = searchModel.error {
            ErrorView(error: error) {
                searchModel.loadManga(searchText: searchText, filters: enabledFilters, force: true)
                await searchModel.waitForSearch()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if searchModel.loadingInitial && searchModel.entries.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear {
                    searchModel.onAppear(searchText: searchText, filters: enabledFilters)
                }
        } else if searchModel.entries.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            MacMangaGrid(
                source: source,
                entries: searchModel.entries,
                onSelect: { manga in
                    path.push(MangaView(source: source, manga: manga, path: path))
                },
                onReachEnd: {
                    guard searchModel.hasMore else { return }
                    Task { await searchModel.loadMore(searchText: searchText, filters: enabledFilters) }
                },
                footer: {
                    if searchModel.hasMore {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .padding()
                    }
                }
            )
        }
    }

    private func saveEnabledFilters(_ filters: [FilterValue]) {
        if let data = try? JSONEncoder().encode(filters) {
            SettingsStore.shared.set(key: "\(source.key).filters", value: data)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !onlySearch {
                Toggle(isOn: $showFilters.animation()) {
                    Label(NSLocalizedString("FILTERS"), systemImage: "line.3.horizontal.decrease")
                }
                .help(NSLocalizedString("FILTERS"))
            }
            Menu {
                Button(NSLocalizedString("SETTINGS"), systemImage: "gear") {
                    showSettings = true
                }
                if source.urls.first != nil {
                    Button(NSLocalizedString("OPEN_WEBSITE"), systemImage: "safari") {
                        openWebsite()
                    }
                }
            } label: {
                Label(NSLocalizedString("MORE_BARBUTTON"), systemImage: "ellipsis")
            }
        }
    }

    private func openWebsite() {
        Task {
            guard
                let url = (try? await source.getBaseUrl()) ?? source.urls.first,
                let scheme = url.scheme,
                scheme.hasPrefix("http")
            else {
                showInvalidURL = true
                return
            }
            NSWorkspace.shared.open(url)
        }
    }
}
#endif
