//
//  MigrateSingleSearchView.swift
//  Aidoku
//
//  Created by skitty on 5/16/26.
//

import AidokuRunner
import SwiftUI

struct MigrateSingleSearchView: View {
    let targetSources: [AidokuRunner.Source]
    let selectedSeries: AidokuRunner.Manga

    var resultSeries: Binding<AidokuRunner.Manga?>?

    struct SearchResult: Identifiable, Equatable {
        let source: AidokuRunner.Source
        let result: AidokuRunner.MangaPageResult

        var id: String { source.id }

        static func == (lhs: SearchResult, rhs: SearchResult) -> Bool {
            lhs.id == rhs.id
        }
    }

    struct SearchRequest: Equatable {
        let id = UUID()
        let query: String
    }

    @State private var query: String
    @State private var results: [SearchResult] = []
    @State private var searchRequest: SearchRequest?
    @State private var searchedSourceKeys: Set<String> = []
    @State private var searcher: MigrationSearcher
    @State private var targetSeries: AidokuRunner.Manga?
    @State private var isMigrating = false
    @State private var showMigrateAlert = false
    @State private var showingFailureAlert = false
    @State private var failureMessage = ""

    @EnvironmentObject private var path: NavigationCoordinator

    @Environment(\.dismiss) private var dismiss

    init(
        targetSources: [AidokuRunner.Source],
        selectedSeries: AidokuRunner.Manga,
        resultSeries: Binding<AidokuRunner.Manga?>? = nil,
        searcher: MigrationSearcher = .init()
    ) {
        self.targetSources = targetSources
        self.selectedSeries = selectedSeries
        self.resultSeries = resultSeries
        self._query = State(initialValue: selectedSeries.title)
        self._searchRequest = State(initialValue: SearchRequest(query: selectedSeries.title))
        self._searcher = State(initialValue: searcher)
    }

    var body: some View {
        List {
            ForEach(results) { searchResult in
                let source = searchResult.source
                let result = searchResult.result
                let id = {
                    var hasher = Hasher()
                    for entry in result.entries {
                        hasher.combine(entry)
                    }
                    return hasher.finalize()
                }()
                if !result.entries.isEmpty {
                    Section {
                        HomeScrollerView(
                            source: source,
                            component: .init(
                                title: nil,
                                value: .scroller(entries: result.entries.map { $0.intoLink() })
                            ),
                            pressAction: { manga in
                                if let resultSeries {
                                    resultSeries.wrappedValue = manga
                                    dismiss()
                                } else {
                                    targetSeries = manga
                                    showMigrateAlert = true
                                }
                            }
                        )
                        .id("\(source.key).\(id)")
                        .listRowBackground(Color.clear)
                        .listRowInsets(.zero)
                        .listRowSeparator(.hidden)
                    } header: {
                        HStack {
                            SourceIconView(
                                sourceId: source.key,
                                imageUrl: source.imageUrl,
                                iconSize: 29
                            )
                            .scaleEffect(0.75)
                            Text(source.name)

                            Spacer()

                            // todo
//                            Button(NSLocalizedString("VIEW_MORE")) {}
                        }
                        .font(.body)
                        .textCase(nil)
                    }
                }
            }
        }
        .listStyle(.grouped)
        .environment(\.defaultMinListRowHeight, 10)
        .customSearchable(
            text: $query,
            hideCancelButton: true,
            hidesNavigationBarDuringPresentation: false,
            hidesSearchBarWhenScrolling: false,
            onSubmit: {
                startSearch()
            }
        )
        .environment(\.autocorrectionDisabled, true)
        .navigationBarBackButtonHidden(isMigrating)
        .alert(NSLocalizedString("MIGRATE_ONE_ITEM?"), isPresented: $showMigrateAlert) {
            Button(NSLocalizedString("CANCEL"), role: .cancel) {
                targetSeries = nil
            }
            Button(NSLocalizedString("COPY")) {
                migrate(copy: true)
            }
            Button(NSLocalizedString("MIGRATE")) {
                migrate(copy: false)
            }
            Button(NSLocalizedString("MIGRATE_WITH_HISTORY")) {
                migrate(copy: true, forceRemoveFromLibrary: true)
            }
            Button(NSLocalizedString("SHOW_ENTRY")) {
                guard let targetSeries else { return }
                path.push(MangaViewController(manga: targetSeries, parent: path.rootViewController))
            }
        }
        .alert(NSLocalizedString("MIGRATION_FAILED"), isPresented: $showingFailureAlert) {
            Button(NSLocalizedString("OK"), role: .cancel) {}
            Button(NSLocalizedString("CLOSE")) {
                path.dismiss()
            }
        } message: {
            Text(failureMessage)
        }
        .task(id: searchRequest) {
            // pushing another screen cancels this, and it runs again on return, so resume unfinished searches
            await search()
        }
    }
}

extension MigrateSingleSearchView {
    func migrate(copy: Bool, forceRemoveFromLibrary: Bool = false) {
        guard
            let targetSeries,
            let appDelegate = UIApplication.shared.appDelegate
        else {
            return
        }
        isMigrating = true
        appDelegate.showLoadingIndicator {
            Task {
                let failedKeys = await MangaManager.shared.migrate(
                    copy: copy,
                    forceRemoveFromLibrary: forceRemoveFromLibrary,
                    fromSeries: [selectedSeries],
                    toSeries: [selectedSeries.identifier: targetSeries]
                )

                NotificationCenter.default.post(name: .updateLibrary, object: nil)
                NotificationCenter.default.post(name: .updateHistory, object: nil)

                await appDelegate.hideLoadingIndicator()

                if failedKeys.isEmpty {
                    path.dismiss()
                } else {
                    isMigrating = false
                    failureMessage = MigrationFailure.message(for: [selectedSeries])
                    showingFailureAlert = true
                }
            }
        }
    }
}

extension MigrateSingleSearchView {
    func startSearch() {
        results = []
        searchedSourceKeys = []
        searchRequest = query.isEmpty ? nil : SearchRequest(query: query)
    }

    func search() async {
        guard let request = searchRequest else { return }

        // the task is only cancelled on the next view update, so also check that the request wasn't replaced
        func isCurrent() -> Bool {
            !Task.isCancelled && searchRequest == request
        }

        let searcher = searcher

        await withTaskGroup(of: (AidokuRunner.Source, AidokuRunner.MangaPageResult?).self) { group in
            var remainingSources = targetSources.filter { !searchedSourceKeys.contains($0.key) }[...]
            var activeTasks = 0

            while isCurrent() {
                while activeTasks < MigrationSearcher.maxConcurrentRequests, let source = remainingSources.popFirst() {
                    let added = group.addTaskUnlessCancelled {
                        (source, await searcher.search(source: source, query: request.query))
                    }
                    guard added else { return }
                    activeTasks += 1
                }

                guard let (source, result) = await group.next() else { break }
                activeTasks -= 1

                guard isCurrent() else { break }

                searchedSourceKeys.insert(source.key)
                if let result {
                    withAnimation {
                        results.append(.init(source: source, result: result))
                    }
                }
            }

            // don't let a replaced search continue requesting sources
            group.cancelAll()
        }
    }
}
