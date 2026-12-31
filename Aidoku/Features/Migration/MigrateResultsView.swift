//
//  MigrateResultsView.swift
//  Aidoku
//
//  Created by skitty on 5/9/26.
//

import AidokuRunner
import SwiftUI

struct MigrateResultsView: View {
    let targetSources: [AidokuRunner.Source]
    @State private var selectedSeries: [AidokuRunner.Manga]
    let forceMigrate: Bool

    enum MigrationState {
        case idle
        case running
        case failed
        case done
    }

    @State private var sourceNames: [String: String] = [:]
    @State private var isLoading = true
    @State private var showingConfirmAlert = false
    @State private var showingFailureAlert = false
    @State private var failureMessage = ""
    @State private var didFailMigration = false
    @State private var searcher = MigrationSearcher()
    @State private var migratedManga: [MangaIdentifier: AidokuRunner.Manga?] = [:]
    @State private var newChapters: [MangaIdentifier: [AidokuRunner.Chapter]] = [:]
    @State private var states: [MangaIdentifier: MigrationState] = [:]

    @EnvironmentObject private var path: NavigationCoordinator

    @Environment(\.dismiss) private var dismiss

    init(
        targetSources: [AidokuRunner.Source],
        selectedSeries: [AidokuRunner.Manga],
        forceMigrate: Bool = false
    ) {
        self.targetSources = targetSources
        self._selectedSeries = State(initialValue: selectedSeries)
        self.forceMigrate = forceMigrate
    }

    var body: some View {
        List {
            ForEach(selectedSeries, id: \.identifier) { series in
                let result = self.migratedMangaBinding(for: series.identifier)
                MangaToMangaView(
                    fromSource: sourceNames[series.sourceKey] ?? series.sourceKey,
                    toSource: result.wrappedValue.flatMap { sourceNames[$0.sourceKey] },
                    fromManga: series,
                    toManga: result,
                    state: states[series.identifier, default: .idle],
                    targetSources: targetSources,
                    searcher: searcher,
                    remove: {
                        remove(manga: series)
                    }
                )
            }
        }
        .listStyle(.plain)
        .navigationTitle(String(format: NSLocalizedString("MIGRATE_%i_OF_%i"), migratedManga.count, selectedSeries.count))
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isLoading {
                    ProgressView()
                } else if forceMigrate {
                    Button(NSLocalizedString("MIGRATE")) {
                        startMigration(copy: false)
                    }
                } else {
                    Menu(NSLocalizedString("CONTINUE")) {
                        Button(NSLocalizedString("COPY")) {
                            startMigration(copy: true)
                        }
                        Button(NSLocalizedString("MIGRATE")) {
                            showingConfirmAlert = true
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(forceMigrate && !didFailMigration)
        .alert(
            {
                let itemCount = migratedManga.filter({ item in
                    item.value != nil && selectedSeries.contains(where: { manga in manga.identifier == item.key })
                }).count
                return itemCount == 1
                    ? NSLocalizedString("MIGRATE_ONE_ITEM?")
                    : String(format: NSLocalizedString("MIGRATE_%i_ITEMS?"), itemCount)
            }(),
            isPresented: $showingConfirmAlert
        ) {
            Button(NSLocalizedString("CANCEL"), role: .cancel) {}
            Button(NSLocalizedString("MIGRATE_WITH_HISTORY")) {
                startMigration(copy: true, forceRemoveFromLibrary: true)
            }
            Button(NSLocalizedString("CONTINUE")) {
                startMigration(copy: false)
            }
        } message: {
            Text(NSLocalizedString("MIGRATE_CONFIRM_TEXT"))
        }
        .alert(NSLocalizedString("MIGRATION_FAILED"), isPresented: $showingFailureAlert) {
            Button(NSLocalizedString("OK"), role: .cancel) {}
            Button(NSLocalizedString("CLOSE")) {
                path.dismiss()
            }
        } message: {
            Text(failureMessage)
        }
        .task {
            // pushing another screen cancels this, and it runs again on return, so resume unfinished matching
            guard isLoading else { return }
            await loadSourceNames()
            await startMatching()
        }
    }
}

extension MigrateResultsView {
    func remove(manga: AidokuRunner.Manga) {
        let key = manga.identifier
        selectedSeries.removeAll { $0.identifier == key }
        newChapters.removeValue(forKey: key)
        migratedManga.removeValue(forKey: key)
        states.removeValue(forKey: key)
    }

    func migratedMangaBinding(for key: MangaIdentifier) -> Binding<AidokuRunner.Manga?> {
        .init(
            get: { self.migratedManga[key, default: nil] },
            set: {
                guard self.selectedSeries.contains(where: { $0.identifier == key }) else { return }
                self.migratedManga[key] = $0
                // also stops a running search from overwriting a manual match
                self.states[key] = $0 == nil ? .failed : .done
                self.newChapters.removeValue(forKey: key)
            }
        )
    }
}

extension MigrateResultsView {
    func loadSourceNames() async {
        var sourceNames: [String: String] = [:]
        let sources = await SourceManager.shared.getLoadedSources()
        for source in sources {
            sourceNames[source.key] = source.name
        }
        self.sourceNames = sourceNames
    }

    /// When cancelled, unfinished series are left as running so that calling this again resumes them.
    func startMatching() async {
        // match from a snapshot, since series can be removed while searching
        let pendingSeries = selectedSeries.filter {
            switch states[$0.identifier, default: .idle] {
                case .idle, .running: true
                case .failed, .done: false
            }
        }
        for series in pendingSeries {
            states[series.identifier] = .running
        }

        enum SearchOutcome {
            case found(AidokuRunner.Manga)
            case notFound
            case cancelled
        }

        let targetSources = targetSources
        let searcher = searcher

        @Sendable nonisolated func search(for manga: AidokuRunner.Manga) async -> (MangaIdentifier, SearchOutcome) {
            // check sources until a manga is found
            for source in targetSources {
                let result = await searcher.search(source: source, query: manga.title)
                guard !Task.isCancelled else {
                    return (manga.identifier, .cancelled)
                }
                if let newManga = result?.entries.first {
                    return (manga.identifier, .found(newManga))
                }
            }
            // didn't find a manga in any of the sources
            return (manga.identifier, .notFound)
        }

        await withTaskGroup(of: (MangaIdentifier, SearchOutcome).self) { group in
            var remainingSeries = pendingSeries[...]
            var activeTasks = 0

            while !Task.isCancelled {
                while activeTasks < MigrationSearcher.maxConcurrentRequests, let manga = remainingSeries.popFirst() {
                    // removed or manually matched series are no longer running
                    guard states[manga.identifier] == .running else { continue }
                    let added = group.addTaskUnlessCancelled {
                        await search(for: manga)
                    }
                    guard added else { return }
                    activeTasks += 1
                }

                guard let (key, outcome) = await group.next() else { break }
                activeTasks -= 1

                guard !Task.isCancelled, states[key] == .running else { continue }

                switch outcome {
                    case .found(let result):
                        withAnimation {
                            migratedManga[key] = result
                            states[key] = .done
                        }
                    case .notFound:
                        states[key] = .failed
                    case .cancelled:
                        break
                }
            }
        }

        guard !Task.isCancelled else { return }

        withAnimation {
            isLoading = false
        }
    }

    func startMigration(copy: Bool, forceRemoveFromLibrary: Bool = false) {
        guard let appDelegate = UIApplication.shared.appDelegate else { return }
        let series = selectedSeries
        let targets = migratedManga
        let progressReporter = MigrationProgressReporter()
        appDelegate.showLoadingIndicator(style: .progress) {
            Task {
                UIApplication.shared.isIdleTimerDisabled = true

                let failedKeys = await MangaManager.shared.migrate(
                    copy: copy,
                    forceRemoveFromLibrary: forceRemoveFromLibrary,
                    fromSeries: series,
                    toSeries: targets,
                    withChapters: newChapters,
                    progressReport: { progress in
                        Task { @MainActor in
                            progressReporter.report(progress)
                        }
                    }
                )
                progressReporter.finish()

                NotificationCenter.default.post(name: .updateLibrary, object: nil)
                NotificationCenter.default.post(name: .updateHistory, object: nil)

                UIApplication.shared.isIdleTimerDisabled = false

                await appDelegate.hideLoadingIndicator()

                if failedKeys.isEmpty {
                    path.dismiss()
                } else {
                    handleFailures(Set(failedKeys), series: series, targets: targets)
                }
            }
        }
    }

    func handleFailures(
        _ failedKeys: Set<MangaIdentifier>,
        series: [AidokuRunner.Manga],
        targets: [MangaIdentifier: AidokuRunner.Manga?]
    ) {
        // drop migrated series, so that retrying doesn't migrate them again
        for manga in series where !failedKeys.contains(manga.identifier) {
            if case .some(.some) = targets[manga.identifier] {
                remove(manga: manga)
            }
        }
        failureMessage = MigrationFailure.message(for: series.filter { failedKeys.contains($0.identifier) })
        didFailMigration = true
        showingFailureAlert = true
    }
}

extension MigrateResultsView {
    struct MangaToMangaView: View {
        let fromSource: String?
        let toSource: String?
        let fromManga: AidokuRunner.Manga
        @Binding var toManga: AidokuRunner.Manga?
        let state: MigrationState
        let targetSources: [AidokuRunner.Source]
        let searcher: MigrationSearcher
        let remove: () -> Void

        private let maxCoverHeight: CGFloat = 240

        @EnvironmentObject private var path: NavigationCoordinator

        private func source(for manga: AidokuRunner.Manga) -> AidokuRunner.Source? {
            targetSources.first { $0.key == manga.sourceKey }
                ?? SourceManager.shared.store.source(for: manga.sourceKey)
        }

        var body: some View {
            HStack {
                VStack(alignment: .leading) {
                    Button {
                        path.push(MangaViewController(manga: fromManga, parent: path.rootViewController))
                    } label: {
                        let source = source(for: fromManga)
                        MangaGridItem(
                            source: source,
                            title: fromManga.title,
                            coverImage: fromManga.cover ?? ""
                        )
                        .id(source?.key) // reload the cover if the source is loaded later
                        .aspectRatio(2/3, contentMode: .fit)
                        .frame(maxHeight: maxCoverHeight) // restrict size on ipads
                    }
                    .buttonStyle(.borderless)

                    Text(fromSource ?? NSLocalizedString("UNKNOWN"))
                        .font(.footnote)
                }

                Image(systemName: "arrow.right")

                VStack(alignment: .leading) {
                    if let toManga {
                        Button {
                            path.push(MangaViewController(manga: toManga, parent: path.rootViewController))
                        } label: {
                            MangaGridItem(
                                source: source(for: toManga),
                                title: toManga.title,
                                coverImage: toManga.cover ?? ""
                            )
                            .id(toManga.identifier) // reload the cover with the right source if the match changes
                            .aspectRatio(2/3, contentMode: .fit)
                            .frame(maxHeight: maxCoverHeight)
                        }
                        .buttonStyle(.borderless)
                    } else {
                        MangaGridItem.placeholder
                            .aspectRatio(2/3, contentMode: .fit)
                            .frame(maxHeight: maxCoverHeight)
                            .overlay {
                                if state == .running {
                                    ProgressView()
                                }
                            }
                    }

                    let subtext = if state == .failed {
                        NSLocalizedString("NOT_FOUND")
                    } else if let toSource {
                        toSource
                    } else {
                        " "
                    }
                    Text(subtext)
                        .font(.footnote)
                }

                Spacer()

                Menu {
                    menuContent
                } label: {
                    Image(systemName: "ellipsis")
                }
                .foregroundStyle(.primary)
                .padding(.leading, 12)
            }
            .padding(.vertical, 2)
            .contextMenu {
                menuContent
            }
        }

        @ContentBuilder
        var menuContent: some View {
            Button {
                path.push(MigrateSingleSearchView(
                    targetSources: targetSources,
                    selectedSeries: fromManga,
                    resultSeries: $toManga,
                    searcher: searcher
                ))
            } label: {
                Label(NSLocalizedString("SEARCH_MANUALLY"), systemImage: "magnifyingglass")
            }
            Button(role: .destructive) {
                remove()
            } label: {
                Label(NSLocalizedString("DONT_MIGRATE"), systemImage: "trash")
            }
        }
    }
}
