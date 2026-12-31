//
//  MacLibraryView.swift
//  Aidoku (macOS)
//
//  Native macOS library, backed by the shared LibraryViewModel.
//  (iOS uses the UIKit LibraryViewController.)
//

#if os(macOS)
import AidokuRunner
import Combine
import SwiftUI

/// Publishes LibraryViewModel state to SwiftUI and keeps it in sync with the
/// same notifications the iOS LibraryViewController observes.
@MainActor
final class MacLibraryStore: ObservableObject {
    let viewModel = LibraryViewModel()

    @Published private(set) var pinnedManga: [MangaInfo] = []
    @Published private(set) var manga: [MangaInfo] = []
    @Published private(set) var categories: [String] = []
    @Published private(set) var filterGroups: [String] = []
    @Published private(set) var isEmptyLibrary = true
    @Published private(set) var loaded = false
    @Published var listView = AppSettings.library.listView.get() {
        didSet { AppSettings.library.listView.set(listView) }
    }
    @Published var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            Task {
                await viewModel.search(query: searchText)
                publish()
            }
        }
    }

    private var cancellables: Set<AnyCancellable> = []
    private var started = false

    var currentCategory: String? { viewModel.currentCategory }
    var sortMethod: LibraryViewModel.SortMethod { viewModel.sortMethod }
    var sortAscending: Bool { viewModel.sortAscending }
    var badgeType: LibraryViewModel.BadgeType { viewModel.badgeType }

    func start() async {
        guard !started else { return }
        started = true
        observe()
        await SourceManager.shared.waitForSourcesLoad()
        await DownloadManager.shared.loadQueueState()
        await viewModel.refreshCategories(skipDataLoad: true)
        await viewModel.loadLibrary()
        await viewModel.fetchDownloadCounts()
        loaded = true
        publish()
    }

    func publish() {
        pinnedManga = viewModel.pinnedManga
        manga = viewModel.manga
        categories = viewModel.categories
        filterGroups = viewModel.filterGroups.map(\.title)
        isEmptyLibrary = viewModel.actuallyEmpty
        objectWillChange.send()
    }

    func reload() async {
        viewModel.reloadSettings()
        await viewModel.loadLibrary()
        publish()
    }

    // MARK: Actions

    func select(category: String?) async {
        viewModel.currentCategory = category
        await viewModel.loadLibrary()
        publish()
    }

    func setSort(_ method: LibraryViewModel.SortMethod) async {
        let ascending = method == viewModel.sortMethod ? !viewModel.sortAscending : false
        await viewModel.setSort(method: method, ascending: ascending)
        publish()
    }

    func toggleFilter(_ method: LibraryFilter.FilterMethod, value: String? = nil) async {
        await viewModel.toggleFilter(method: method, value: value)
        publish()
    }

    func filterState(_ method: LibraryFilter.FilterMethod, value: String? = nil) -> LibraryFilter? {
        viewModel.filters.first { $0.type == method && $0.value == value }
    }

    func clearFilters() async {
        for filter in viewModel.filters {
            // toggling twice (include -> exclude -> removed) clears a filter
            await viewModel.toggleFilter(method: filter.type, value: filter.value)
            if filterState(filter.type, value: filter.value) != nil {
                await viewModel.toggleFilter(method: filter.type, value: filter.value)
            }
        }
        publish()
    }

    func opened(_ info: MangaInfo) {
        guard !AppSettings.general.incognitoMode.get() else { return }
        Task {
            await CoreDataManager.shared.setOpened(mangaId: info.id)
            await viewModel.mangaOpened(mangaId: info.id)
            publish()
        }
    }

    func remove(_ infos: [MangaInfo]) async {
        await viewModel.removeFromLibrary(mangaIds: infos.map(\.id))
        publish()
    }

    func refreshLibrary() {
        Task {
            await MangaManager.shared.backgroundRefreshLibrary(
                category: viewModel.isInRealCategory ? viewModel.currentCategory : nil,
                skipReachabilityCheck: true
            )
        }
    }

    // MARK: Notifications (mirrors LibraryViewController.observe())

    private func on(_ name: Notification.Name, _ handler: @escaping @MainActor (Notification) async -> Void) {
        NotificationCenter.default.publisher(for: name)
            .receive(on: DispatchQueue.main)
            .sink { notification in
                Task { @MainActor in await handler(notification) }
            }
            .store(in: &cancellables)
    }

    private func observe() {
        on(.updateLibrary) { [weak self] _ in await self?.reload() }
        on(.updateCategories) { [weak self] _ in
            await self?.viewModel.refreshCategories()
            self?.publish()
        }
        on(.updateMangaCategories) { [weak self] _ in
            guard let self, self.viewModel.currentCategory != nil else { return }
            await self.viewModel.loadLibrary()
            self.publish()
        }
        on(.updateManga) { [weak self] notification in
            guard let self, let id = notification.object as? MangaIdentifier else { return }
            let reloaded = AppSettings.general.incognitoMode.get()
                ? false
                : await self.viewModel.mangaOpened(mangaId: id)
            if !reloaded {
                if self.viewModel.sortMethod == .lastUpdated || self.viewModel.sortMethod == .lastChapter {
                    await self.viewModel.loadLibrary()
                } else {
                    await self.viewModel.fetchUnreads(for: id)
                }
            }
            self.publish()
        }
        on(.openedManga) { [weak self] notification in
            guard let self, let id = notification.object as? MangaIdentifier else { return }
            await self.viewModel.mangaOpened(mangaId: id)
            self.publish()
        }
        on(.filteredChapters) { [weak self] notification in
            guard let self, let id = notification.object as? MangaIdentifier else { return }
            await self.viewModel.fetchUnreads(for: id)
            self.publish()
        }
        on(.updateHistory) { [weak self] _ in
            guard let self else { return }
            await self.viewModel.fetchUnreads()
            if self.viewModel.pinType != .unread {
                await self.viewModel.loadLibrary()
            }
            self.publish()
        }
        on(.historyAdded) { [weak self] notification in
            guard let self, let chapters = notification.object as? [ChapterIdentifier] else { return }
            let manga = Array(Set(chapters.map { MangaInfo(id: $0.mangaIdentifier) }))
            await self.viewModel.updateHistory(for: manga, read: true)
            self.publish()
        }
        on(.historyRemoved) { [weak self] notification in
            guard let self else { return }
            var manga: [MangaInfo] = []
            if let chapters = notification.object as? [ChapterIdentifier] {
                manga = Array(Set(chapters.map { MangaInfo(id: $0.mangaIdentifier) }))
            } else if let mangaId = notification.object as? MangaIdentifier {
                manga = [MangaInfo(id: mangaId)]
            }
            await self.viewModel.updateHistory(for: manga, read: false)
            self.publish()
        }
        on(.historySet) { [weak self] notification in
            guard let self, let item = notification.object as? (chapterId: ChapterIdentifier, page: Int) else { return }
            await self.viewModel.mangaRead(mangaId: item.chapterId.mangaIdentifier)
            self.publish()
        }
        for name: Notification.Name in [.downloadFinished, .downloadRemoved, .downloadsRemoved] {
            on(name) { [weak self] _ in
                await self?.viewModel.fetchDownloadCounts()
                self?.publish()
            }
        }
        on(Notification.Name(AppSettings.library.pinTitles.key)) { [weak self] _ in
            guard let self else { return }
            self.viewModel.pinType = self.viewModel.getPinType()
            await self.viewModel.loadLibrary()
            self.publish()
        }
        for key in [AppSettings.library.unreadChapterBadges.key, AppSettings.library.downloadedChapterBadges.key] {
            on(Notification.Name(key)) { [weak self] _ in
                guard let self else { return }
                var badges: LibraryViewModel.BadgeType = []
                if AppSettings.library.unreadChapterBadges.get() { badges.insert(.unread) }
                if AppSettings.library.downloadedChapterBadges.get() { badges.insert(.downloaded) }
                self.viewModel.badgeType = badges
                self.publish()
            }
        }
    }
}

struct MacLibraryView: View {
    @StateObject private var store = MacLibraryStore()
    @EnvironmentObject private var path: NavigationCoordinator
    @EnvironmentObject private var appDelegate: AppDelegate

    @State private var removeCandidates: [MangaInfo] = []
    @State private var showRemoveConfirm = false
    @State private var showDownloadQueue = false

    var body: some View {
        content
            .navigationTitle(store.currentCategory.flatMap { $0.isEmpty ? NSLocalizedString("UNCATEGORIZED") : $0 }
                ?? NSLocalizedString("LIBRARY"))
            .searchable(
                text: $store.searchText,
                prompt: store.currentCategory == nil
                    ? NSLocalizedString("LIBRARY_SEARCH")
                    : NSLocalizedString("CATEGORY_SEARCH")
            )
            .toolbar { toolbarContent }
            .sheet(isPresented: $showDownloadQueue) {
                NavigationStack {
                    DownloadQueueView()
                        .navigationTitle(NSLocalizedString("DOWNLOAD_QUEUE"))
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(NSLocalizedString("DONE")) { showDownloadQueue = false }
                            }
                        }
                }
                .frame(minWidth: 380, idealWidth: 480, minHeight: 360, idealHeight: 560)
            }
            .task { await store.start() }
            .confirmationDialog(
                NSLocalizedString("REMOVE_FROM_LIBRARY_CONFIRM"),
                isPresented: $showRemoveConfirm
            ) {
                Button(NSLocalizedString("REMOVE"), role: .destructive) {
                    let items = removeCandidates
                    Task { await store.remove(items) }
                }
                Button(NSLocalizedString("CANCEL"), role: .cancel) {}
            } message: {
                Text(NSLocalizedString("REMOVE_FROM_LIBRARY_CONFIRM_TEXT"))
            }
    }

    @ViewBuilder
    private var content: some View {
        let all = store.pinnedManga + store.manga
        if !store.loaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if all.isEmpty {
            if store.isEmptyLibrary {
                ContentUnavailableView(
                    NSLocalizedString("LIBRARY_EMPTY"),
                    systemImage: "books.vertical",
                    description: Text(NSLocalizedString("LIBRARY_ADD_CONTENT"))
                )
            } else if !store.searchText.isEmpty {
                ContentUnavailableView.search(text: store.searchText)
            } else {
                ContentUnavailableView(
                    NSLocalizedString("NO_RESULTS"),
                    systemImage: "line.3.horizontal.decrease",
                    description: Text(NSLocalizedString("LIBRARY_ADJUST_FILTERS"))
                )
            }
        } else if store.listView {
            listContent
        } else {
            gridContent
        }
    }

    // MARK: Grid

    private var gridContent: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 130, maximum: 210), spacing: 12)],
                spacing: 12
            ) {
                ForEach(store.pinnedManga + store.manga, id: \.self) { info in
                    Button {
                        open(info)
                    } label: {
                        MangaGridItem(
                            source: SourceManager.shared.store.source(for: info.id.sourceKey),
                            title: info.title ?? "",
                            coverImage: info.coverUrl?.absoluteString ?? ""
                        )
                        .overlay(alignment: .topLeading) { badges(for: info) }
                    }
                    .buttonStyle(.plain)
                    .contextMenu { contextMenu(for: info) }
                }
            }
            .padding(16)
        }
    }

    // MARK: List

    private var listContent: some View {
        List {
            ForEach(store.pinnedManga + store.manga, id: \.self) { info in
                Button {
                    open(info)
                } label: {
                    HStack(spacing: 12) {
                        MangaCoverView(
                            source: SourceManager.shared.store.source(for: info.id.sourceKey),
                            coverImage: info.coverUrl?.absoluteString ?? "",
                            width: 48,
                            height: 72,
                            downsampleWidth: 120
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(info.title ?? "")
                                .font(.headline)
                                .lineLimit(2)
                            if let author = info.author, !author.isEmpty {
                                Text(author)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        badges(for: info)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { contextMenu(for: info) }
            }
        }
        .listStyle(.inset)
    }

    // MARK: Badges

    @ViewBuilder
    private func badges(for info: MangaInfo) -> some View {
        let showUnread = store.badgeType.contains(.unread) && info.unread > 0
        let showDownloads = store.badgeType.contains(.downloaded) && info.downloads > 0
        if showUnread || showDownloads {
            HStack(spacing: 0) {
                if showUnread {
                    Text("\(info.unread)")
                        .padding(.horizontal, 6)
                        .background(Color.accentColor)
                }
                if showDownloads {
                    Text("\(info.downloads)")
                        .padding(.horizontal, 6)
                        .background(Color.indigo)
                }
            }
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.vertical, 2)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .padding(6)
        }
    }

    // MARK: Context menu

    @ViewBuilder
    private func contextMenu(for info: MangaInfo) -> some View {
        Button {
            openDetails(info)
        } label: {
            Label(NSLocalizedString("VIEW_SERIES"), systemImage: "book")
        }
        Button {
            continueReading(info)
        } label: {
            Label(NSLocalizedString("CONTINUE_READING"), systemImage: "play.fill")
        }
        if !store.categories.isEmpty {
            Button {
                path.present(MacCategorySelectView(manga: info.toManga().toNew()))
            } label: {
                Label(NSLocalizedString("EDIT_CATEGORIES"), systemImage: "folder.badge.gearshape")
            }
        }
        Divider()
        Button(role: .destructive) {
            removeCandidates = [info]
            showRemoveConfirm = true
        } label: {
            Label(NSLocalizedString("REMOVE_FROM_LIBRARY"), systemImage: "trash")
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                path.push(MangaUpdatesView(), title: NSLocalizedString("MANGA_UPDATES"))
            } label: {
                Label(NSLocalizedString("MANGA_UPDATES"), systemImage: "bell")
            }
            .help(NSLocalizedString("MANGA_UPDATES"))
            Button {
                showDownloadQueue = true
            } label: {
                Label(NSLocalizedString("DOWNLOAD_QUEUE"), systemImage: "square.and.arrow.down")
            }
            .help(NSLocalizedString("DOWNLOAD_QUEUE"))
            if !store.categories.isEmpty || !store.filterGroups.isEmpty {
                categoryMenu
            }
            sortFilterMenu
            Picker(NSLocalizedString("LAYOUT"), selection: $store.listView) {
                Label(NSLocalizedString("LAYOUT_GRID"), systemImage: "square.grid.2x2").tag(false)
                Label(NSLocalizedString("LAYOUT_LIST"), systemImage: "list.bullet").tag(true)
            }
            .pickerStyle(.segmented)
            .help(NSLocalizedString("LAYOUT"))
            Button {
                store.refreshLibrary()
            } label: {
                if let progress = appDelegate.libraryRefreshProgress {
                    ProgressView(value: Double(progress))
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                } else {
                    Label(NSLocalizedString("REFRESH_LIBRARY"), systemImage: "arrow.clockwise")
                }
            }
            .disabled(appDelegate.libraryRefreshProgress != nil)
            .keyboardShortcut("r", modifiers: .command)
            .help(NSLocalizedString("REFRESH_LIBRARY"))
        }
    }

    private var categoryMenu: some View {
        Menu {
            Picker(NSLocalizedString("CATEGORIES"), selection: Binding(
                get: { store.currentCategory },
                set: { category in Task { await store.select(category: category) } }
            )) {
                Text(NSLocalizedString("ALL")).tag(String?.none)
                if AppSettings.library.showUncategorizedCategory.get() {
                    Text(NSLocalizedString("UNCATEGORIZED")).tag(String?.some(""))
                }
                ForEach(store.categories, id: \.self) { category in
                    Text(category).tag(String?.some(category))
                }
                ForEach(store.filterGroups, id: \.self) { group in
                    Text(group).tag(String?.some(group))
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(NSLocalizedString("CATEGORIES"), systemImage: "folder")
        }
        .help(NSLocalizedString("CATEGORIES"))
    }

    private var sortFilterMenu: some View {
        Menu {
            Section(NSLocalizedString("SORT_BY")) {
                ForEach(LibraryViewModel.SortMethod.allCases, id: \.self) { method in
                    Button {
                        Task { await store.setSort(method) }
                    } label: {
                        if store.sortMethod == method {
                            Label(
                                store.sortAscending ? method.ascendingTitle : method.descendingTitle,
                                systemImage: store.sortAscending ? "chevron.up" : "chevron.down"
                            )
                        } else {
                            Text(method.title)
                        }
                    }
                }
            }
            Section(NSLocalizedString("FILTERS")) {
                ForEach(LibraryFilter.FilterMethod.allCases.filter(\.isAvailable), id: \.self) { method in
                    let state = store.filterState(method)
                    Button {
                        Task { await store.toggleFilter(method) }
                    } label: {
                        if let state {
                            Label(method.title, systemImage: state.exclude ? "xmark" : "checkmark")
                        } else {
                            Text(method.title)
                        }
                    }
                }
                if !store.viewModel.filters.isEmpty {
                    Button(NSLocalizedString("CLEAR_FILTERS"), role: .destructive) {
                        Task { await store.clearFilters() }
                    }
                }
            }
        } label: {
            Label(NSLocalizedString("SORT_BY"), systemImage: "line.3.horizontal.decrease")
        }
        .help(NSLocalizedString("SORT_BY"))
    }

    // MARK: Navigation

    private func open(_ info: MangaInfo) {
        if AppSettings.library.opensReaderView.get() {
            continueReading(info)
        } else {
            openDetails(info)
        }
    }

    private func openDetails(_ info: MangaInfo) {
        store.opened(info)
        path.push(MangaView(manga: info.toManga().toNew(), path: path))
    }

    /// Opens the reader at the next unread chapter, or the series page if there is none.
    private func continueReading(_ info: MangaInfo) {
        Task {
            let (chapters, nextChapter) = await MangaManager.shared.getNextChapter(mangaId: info.id)
            guard
                let chapter = nextChapter,
                let source = await SourceManager.shared.source(for: info.id.sourceKey)
            else {
                openDetails(info)
                return
            }
            store.opened(info)
            appDelegate.openReader(
                source: source,
                manga: AidokuRunner.Manga(
                    sourceKey: info.id.sourceKey,
                    key: info.id.mangaKey,
                    title: info.title ?? "",
                    chapters: chapters
                ),
                chapter: chapter
            )
        }
    }
}
#endif
