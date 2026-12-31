//
//  MacSearchView.swift
//  Aidoku (macOS)
//
//  SwiftUI replacement for SearchViewController on macOS: hosts the shared
//  SearchContentView (global search across sources + history) with the same
//  content-rating / language / source filters, persisted under "Search.filters".
//

#if os(macOS)
import AidokuRunner
import SwiftUI

struct MacSearchView: View {
    @EnvironmentObject private var path: NavigationCoordinator
    @EnvironmentObject private var appDelegate: AppDelegate

    @StateObject private var viewModel = SearchContentView.ViewModel()

    @State private var searchText = ""
    @State private var searchCommitToggle = false
    @State private var filters: [FilterValue] = Self.storedFilters
    @State private var sources: [AidokuRunner.Source] = []
    @State private var sourceLanguages: [(title: String, value: String)] = []
    @State private var hasLoadedSources = false
    @State private var isSearchPresented = true

    var body: some View {
        SearchContentView(
            viewModel: viewModel,
            searchText: $searchText,
            searchCommitToggle: $searchCommitToggle,
            filters: $filters,
            openResult: open(result:),
            dismissKeyboard: { isSearchPresented = false },
            path: path
        )
        .safeAreaInset(edge: .top, spacing: 0) {
            FilterHeaderView(filters: filterDefinitions, enabledFilters: $filters)
                .padding(.vertical, 8)
                .background(.bar)
        }
        .navigationTitle(NSLocalizedString("SEARCH"))
        .searchable(text: $searchText, isPresented: $isSearchPresented, prompt: NSLocalizedString("SEARCH"))
        .onSubmit(of: .search) {
            searchCommitToggle.toggle()
        }
        .onChange(of: filters) { _, filters in
            viewModel.filters = filters
            if let data = try? JSONEncoder().encode(filters) {
                UserDefaults.standard.set(data, forKey: "Search.filters")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .updateSourceList)) { _ in
            Task { await loadSources() }
        }
        .onReceive(appDelegate.$pendingSearchQuery) { query in
            guard let query else { return }
            appDelegate.pendingSearchQuery = nil
            search(for: query)
        }
        .task {
            viewModel.filters = filters
            if !hasLoadedSources {
                await loadSources()
            }
        }
    }

    private static var storedFilters: [FilterValue] {
        UserDefaults.standard.data(forKey: "Search.filters")
            .flatMap { try? JSONDecoder().decode([FilterValue].self, from: $0) } ?? []
    }

    /// Same filter set as SearchViewController.headerView.
    private var filterDefinitions: [AidokuRunner.Filter] {
        var filters: [AidokuRunner.Filter] = [
            .init(
                id: "contentRating",
                title: NSLocalizedString("CONTENT_RATING"),
                value: .multiselect(.init(
                    canExclude: true,
                    options: SourceContentRating.allCases.map { $0.title },
                    ids: SourceContentRating.allCases.map { $0.toString() }
                ))
            )
        ]
        if !sourceLanguages.isEmpty {
            filters.append(.init(
                id: "languages",
                title: NSLocalizedString("LANGUAGES"),
                value: .multiselect(.init(
                    canExclude: true,
                    usesTagStyle: true,
                    options: sourceLanguages.map { $0.title },
                    ids: sourceLanguages.map { $0.value }
                ))
            ))
        }
        if !sources.isEmpty {
            filters.append(.init(
                id: "sources",
                title: NSLocalizedString("SOURCES"),
                value: .multiselect(.init(
                    canExclude: true,
                    options: sources.map { $0.name },
                    ids: sources.map { $0.key }
                ))
            ))
        }
        return filters
    }

    private func search(for query: String) {
        viewModel.isLoading = !query.isEmpty
        searchText = query
        Task {
            if !hasLoadedSources {
                await loadSources()
            }
            guard searchText == query else { return }
            viewModel.search(query: query, delay: false)
        }
    }

    private func loadSources() async {
        sources = await SourceManager.shared.getLoadedSources(sorted: true)
        viewModel.sources = sources
        hasLoadedSources = true

        var languages: Set<String> = []
        for source in sources {
            languages.formUnion(source.getSelectedLanguages())
        }
        let hasMulti = languages.remove("multi") != nil
        var sorted = languages.sorted()
        if hasMulti {
            sorted.insert("multi", at: 0)
        }
        sourceLanguages = sorted.map { (title: SourceLanguage.displayName(for: $0), value: $0) }

        // drop filters that reference removed sources
        let validSourceIds = Set(sources.map(\.key))
        filters = filters.compactMap {
            guard case let .multiselect(id, included, excluded) = $0, id == "sources" else { return $0 }
            let validIncluded = included.filter { validSourceIds.contains($0) }
            let validExcluded = excluded.filter { validSourceIds.contains($0) }
            if validIncluded.isEmpty && validExcluded.isEmpty { return nil }
            return .multiselect(id: id, included: validIncluded, excluded: validExcluded)
        }
    }

    private func open(result: SearchContentView.ViewModel.SearchResult) {
        path.push(
            MacSourceView(source: result.source, onlySearch: true, searchQuery: searchText),
            title: result.source.name
        )
    }
}
#endif
