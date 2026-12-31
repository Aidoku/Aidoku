//
//  MangaView.swift
//  Aidoku
//
//  Created by Skitty on 8/14/23.
//

import AidokuRunner
import NukeUI
import SwiftUI

struct MangaView: View {
    @StateObject private var viewModel: ViewModel

    @State private var targetChapterKey: String?
    @State private var openAction: OpenAction?

    @State private var editMode = EditMode.inactive
    @State private var selectedChapters = Set<String>()

    @State private var showingCoverView = false
    @State private var showRemoveAllConfirm = false
    @State private var showRemoveSelectedConfirm = false
    @State private var showConnectionAlert = false

    @State private var detailsLoaded = false
    @State private var descriptionExpanded = false

#if !os(macOS)
    @State private var loadingAlert: UIAlertController?
#endif

    @State private var openChapter: AidokuRunner.Chapter?

    @StateObject private var refreshController = RefreshController()

    private var path: NavigationCoordinator

    @Namespace private var transitionNamespace

    enum OpenAction: String {
        case read
        case readNext
        case readLatest
    }

    init(
        source: AidokuRunner.Source? = nil,
        manga: AidokuRunner.Manga,
        path: NavigationCoordinator,
        chapterKey: String? = nil,
        openAction: OpenAction? = nil
    ) {
        let source = source ?? SourceManager.shared.store.source(for: manga.sourceKey)
        self._viewModel = StateObject(wrappedValue: ViewModel(source: source, manga: manga))
        self.path = path
        self._targetChapterKey = State(initialValue: chapterKey)
        self._openAction = State(initialValue: openAction)
    }

    var body: some View {
        let list = ScrollViewReader { proxy in
            List(selection: $selectedChapters) {
                headerView

                if let error = viewModel.error {
                    ErrorView(
                        error: error,
                        restart: { try await viewModel.source?.restart() },
                        retry: {
                            viewModel.error = nil
                            await viewModel.fetchData()
                        }
                    )
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(viewModel.chapters.indices, id: \.self) { index in
                        let chapter = viewModel.chapters[index]
                        viewForChapter(chapter, index: index)
                    }

                    // hide the separator if there are no chapters, or all the chapters are filtered and the other section is shown
                    if !viewModel.chapters.isEmpty || (!(viewModel.manga.chapters?.isEmpty ?? true) && !viewModel.otherDownloadedChapters.isEmpty) {
                        bottomSeparator
                    }
                }

                if !viewModel.otherDownloadedChapters.isEmpty {
                    VStack {
                        HStack {
                            Text(NSLocalizedString("DOWNLOADED_CHAPTERS"))
                                .font(.headline)
                            Spacer()
                        }
                        .padding(.horizontal, 20)
                        ListDivider()
                    }
                    .listRowInsets(.zero)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                    ForEach(viewModel.otherDownloadedChapters.indices, id: \.self) { index in
                        let chapter = viewModel.otherDownloadedChapters[index]
                        viewForChapter(chapter, index: index, secondSection: true)
                    }

                    bottomSeparator
                }
            }
            // decrease the min row height for the bottom separator/spacing
            .environment(\.defaultMinListRowHeight, 10)
            .transition(.opacity)
            .listStyle(.plain)
            .refreshable {
                await viewModel.refresh()
            }
#if os(macOS)
            .onAppear {
                refreshController.action = { [weak viewModel] in await viewModel?.refresh() }
            }
#else
            .introspect(.list, on: .iOS(.v18, .v26, .v27)) { list in
                refreshController.list = list
            }
#endif
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialogOrAlert(
                NSLocalizedString("REMOVE_ALL_DOWNLOADS"),
                isPresented: $showRemoveAllConfirm,
                actions: {
                    Button(NSLocalizedString("CANCEL"), role: .cancel) {}
                    Button(NSLocalizedString("REMOVE"), role: .destructive) {
                        Task {
                            await DownloadManager.shared.deleteChapters(for: viewModel.manga.identifier)
                        }
                    }
                },
                message: {
                    Text(NSLocalizedString("REMOVE_ALL_DOWNLOADS_CONFIRM"))
                }
            )
            .confirmationDialogOrAlert(
                NSLocalizedString("REMOVE_DOWNLOADS"),
                isPresented: $showRemoveSelectedConfirm,
                actions: {
                    Button(NSLocalizedString("CANCEL"), role: .cancel) {}
                    Button(NSLocalizedString("REMOVE"), role: .destructive) {
                        Task {
                            await DownloadManager.shared.delete(chapters: selectedChapters.map {
                                .init(
                                    sourceKey: viewModel.manga.sourceKey,
                                    mangaKey: viewModel.manga.key,
                                    chapterKey: $0
                                )
                            })
                            withAnimation {
                                editMode = .inactive
                            }
                        }
                    }
                },
                message: {
                    Text(NSLocalizedString("REMOVE_DOWNLOADS_CONFIRM"))
                }
            )
            .alert(
                NSLocalizedString("NO_WIFI_ALERT_TITLE"),
                isPresented: $showConnectionAlert,
                actions: {
                    Button(NSLocalizedString("OK"), role: .cancel) {}
                },
                message: {
                    Text(NSLocalizedString("NO_WIFI_ALERT_MESSAGE"))
                }
            )
            .scrollBackgroundHiddenPlease()
            .navigationBarBackButtonHidden(editMode == .active)
            .fullScreenCover(isPresented: $showingCoverView) {
                MangaCoverPageView(
                    source: viewModel.source,
                    manga: viewModel.manga
                )
                .navigationTransitionZoom(sourceID: viewModel.manga.identifier, in: transitionNamespace)
            }
            .task {
                guard !detailsLoaded else { return }

                await viewModel.checkForCategories()
                await viewModel.markUpdatesViewed()
                await viewModel.fetchDetails()

                if let openAction {
                    switch openAction {
                        case .read:
                            if let targetChapterKey, let chapter = viewModel.chapters.first(where: { $0.key == targetChapterKey }) {
                                openChapter = chapter
                            }
                        case .readNext:
                            if let nextChapter = viewModel.nextChapter {
                                openChapter = nextChapter
                            }
                        case .readLatest:
                            if let latestChapter = viewModel.chapters.first {
                                openChapter = latestChapter
                            }
                    }
                } else if let targetChapterKey {
                    withAnimation {
                        proxy.scrollTo(targetChapterKey, anchor: .center)
                    }
                }
                self.openAction = nil
                self.targetChapterKey = nil

                await viewModel.syncTrackerProgress()

                detailsLoaded = true
            }
            .onAppear {
                viewModel.refreshReadButtonState()
            }
#if !os(macOS)
            .onChange(of: editMode) { mode in
                guard let navigationController = path.rootViewController?.navigationController
                else { return }
                if mode == .active {
                    navigationController.setDismissGesturesEnabled(false)
                    UIView.animate(withDuration: 0.3) {
                        navigationController.isToolbarHidden = false
                        navigationController.toolbar.alpha = 1
                        if #available(iOS 26.0, *) {
                            (navigationController.tabBarController as? TabBarController)?.setTabBarHidden(true)
                        }
                    }
                } else {
                    navigationController.setDismissGesturesEnabled(true)
                    UIView.animate(withDuration: 0.3) {
                        navigationController.toolbar.alpha = 0
                        if #available(iOS 26.0, *) {
                            (navigationController.tabBarController as? TabBarController)?.setTabBarHidden(false)
                        }
                    } completion: { _ in
                        navigationController.isToolbarHidden = true
                    }
                }
            }
#endif
#if os(macOS)
            // macOS: the reader covers the whole main window (see MacRootView)
            .onChange(of: openChapter) { _, chapter in
                guard let chapter else { return }
                UIApplication.shared.appDelegate?.openReader(
                    source: viewModel.source,
                    manga: readerManga(for: chapter),
                    chapter: chapter
                )
                openChapter = nil
            }
#else
            .fullScreenCover(item: $openChapter) { chapter in
                SwiftUIReaderNavigationController(
                    source: viewModel.source,
                    manga: {
                        var mangaWithFilteredChapters = viewModel.manga
                        // chapters that are only downloaded are read in order with each other
                        let chapters = if viewModel.otherDownloadedChapters.contains(chapter) {
                            viewModel.otherDownloadedChapters
                        } else {
                            viewModel.chapters
                        }
                        mangaWithFilteredChapters.chapters = if viewModel.chapterSortAscending {
                            chapters.reversed()
                        } else {
                            chapters
                        }
                        return mangaWithFilteredChapters
                    }(),
                    chapter: chapter
                )
                .ignoresSafeArea()
                .navigationTransitionZoom(sourceID: chapter, in: transitionNamespace)
            }
#endif
            .environment(\.editMode, $editMode)
            .clearsStaleListSelection(selectedChapters)
        }

        if #available(iOS 26.0, *) {
            list
                .toolbar {
                    toolbarContentiOS26
                }
        } else {
            list
                .toolbar {
                    toolbarContentBase

                    ToolbarItemGroup(placement: .bottomBar) {
                        if editMode == .active {
                            toolbar
                        }
                    }
                }
        }
    }
}

extension MangaView {
    var headerView: some View {
        ZStack {
            MangaDetailsHeaderView(
                source: $viewModel.source,
                manga: $viewModel.manga,
                chapters: $viewModel.chapters,
                nextChapter: $viewModel.nextChapter,
                readingInProgress: $viewModel.readingInProgress,
                allChaptersLocked: $viewModel.allChaptersLocked,
                allChaptersRead: $viewModel.allChaptersRead,
                initialDataLoaded: $viewModel.initialDataLoaded,
                bookmarked: $viewModel.bookmarked,
                hasCategories: $viewModel.hasCategories,
                coverPressed: $showingCoverView,
                chapterSortOption: $viewModel.chapterSortOption,
                chapterSortAscending: $viewModel.chapterSortAscending,
                filters: $viewModel.chapterFilters,
                langFilter: $viewModel.chapterLangFilter,
                scanlatorFilter: $viewModel.chapterScanlatorFilter,
                descriptionExpanded: $descriptionExpanded,
                chapterTitleDisplayMode: $viewModel.chapterTitleDisplayMode,
                hasOtherDownloads: !viewModel.otherDownloadedChapters.isEmpty,
                transitionNamespace: transitionNamespace,
                onTitlePressed: {
#if os(macOS)
                    UIApplication.shared.appDelegate?.search(for: viewModel.manga.title)
#else
                    guard let tabBarController = path.rootViewController?.tabBarController as? TabBarController else {
                        return
                    }
                    tabBarController.search(for: viewModel.manga.title)
#endif
                },
                onTrackerButtonPressed: {
#if os(macOS)
                    // the iOS modal controller only hosts TrackerListView; present it as a sheet
                    path.present(
                        TrackerListView(manga: viewModel.manga)
                            .frame(minWidth: 380, idealWidth: 460, minHeight: 360, idealHeight: 560)
                    )
#else
                    let vc = TrackerModalViewController(manga: viewModel.manga)
                    vc.modalPresentationStyle = .overFullScreen
                    path.present(vc, animated: false)
#endif
                },
                onReadButtonPressed: {
                    if let nextChapter = viewModel.nextChapter {
                        openChapter = nextChapter
                    }
                }
            )
            .environmentObject(path)
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        }
        .listRowInsets(.zero)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    var bottomSeparator: some View {
        VStack {
            ListDivider() // final, full width separator
            Color.clear.frame(height: 28) // padding for bottom of list
        }
        .padding(.top, {
            // add a little spacing above on ios 15, since the separator ends up hidden
            if #available(iOS 16.0, *) { 0 } else { 0.5 }
        }())
        .listRowSeparator(.hidden)
        .listRowInsets(.zero)
    }

    @ContentBuilder
    func viewForChapter(_ chapter: AidokuRunner.Chapter, index: Int, secondSection: Bool = false) -> some View {
        let last = if viewModel.chapterSortAscending {
            index == 0
        } else {
            index == (secondSection ? viewModel.otherDownloadedChapters : viewModel.chapters).count - 1
        }
        let downloadStatus = viewModel.downloadStatus[chapter.key, default: .none]
        let downloaded = downloadStatus == .finished
        let locked = chapter.locked && !downloaded
        let opacity: Double = if #available(iOS 17.0, *), locked {
            0.5
        } else {
            1
        }

        ChapterCellView(
            source: viewModel.source,
            sourceKey: viewModel.manga.sourceKey,
            chapter: chapter,
            read: viewModel.readingHistory[chapter.key]?.page == -1,
            page: viewModel.readingHistory[chapter.key]?.page,
            downloadStatus: downloadStatus,
            downloadProgress: viewModel.downloadProgress[chapter.key],
            displayMode: viewModel.chapterTitleDisplayMode,
            isEditing: editMode == .active
        ) {
            if editMode == .inactive {
                openChapter = chapter
            } else {
                if selectedChapters.contains(chapter.key) {
                    selectedChapters.remove(chapter.key)
                } else {
                    selectedChapters.insert(chapter.key)
                }
            }
        } contextMenu: {
            contextMenu(
                chapter: chapter,
                downloadStatus: downloadStatus,
                index: index,
                last: last,
                secondSection: secondSection
            )
        }
        // use equatableview to determine when to refresh the view
        // improves the scrolling performance of the list
        .equatable()
        .listRowInsets(.zero)
        .disabled(locked)
        .opacity(opacity)
        .id(chapter.key)
        .tag(chapter.key, selectable: !locked)
        .matchedTransitionSourcePlease(id: chapter, in: transitionNamespace)
    }

    @ContentBuilder
    func contextMenu(
        chapter: AidokuRunner.Chapter,
        downloadStatus: DownloadStatus,
        index: Int,
        last: Bool,
        secondSection: Bool
    ) -> some View {
        let identifier = ChapterIdentifier(
            sourceKey: viewModel.manga.sourceKey,
            mangaKey: viewModel.manga.key,
            chapterKey: chapter.key
        )

        let hasDownloadButton = viewModel.source != nil && !viewModel.manga.isLocal() && downloadStatus != .finished && downloadStatus != .downloading
        let hasShareButton = downloadStatus == .finished || chapter.url != nil
        Section {
            let inControlGroup = hasDownloadButton && hasShareButton
            let buttons = Group {
                if hasDownloadButton {
                    Button {
                        let downloadOnlyOnWifi = AppSettings.downloads.downloadOnlyOnWifi.get()
                        if
                            downloadOnlyOnWifi && Reachability.getConnectionType() == .wifi
                                || !downloadOnlyOnWifi
                        {
                            Task {
                                await DownloadManager.shared.download(
                                    manga: viewModel.manga,
                                    chapters: [chapter]
                                )
                            }
                        } else {
                            showConnectionAlert = true
                        }
                    } label: {
                        Label(
                            NSLocalizedString("DOWNLOAD"),
                            systemImage: inControlGroup ? "arrow.down.circle.fill" : "arrow.down.circle"
                        )
                    }
                }
                if hasShareButton {
                    Button {
                        showShareSheet(chapter: chapter)
                    } label: {
                        Label(
                            NSLocalizedString("SHARE"),
                            systemImage: inControlGroup ? "square.and.arrow.up.fill" : "square.and.arrow.up"
                        )
                    }
                }
            }
            if inControlGroup {
                ControlGroup {
                    buttons
                }
            } else {
                buttons
            }
        }

        Section {
            if viewModel.readingHistory[chapter.key]?.page != nil {
                Button {
                    Task {
                        await viewModel.markUnread(chapters: [chapter])
                    }
                } label: {
                    Label(NSLocalizedString("MARK_UNREAD"), systemImage: "minus.circle")
                }
            }
            if viewModel.readingHistory[chapter.key]?.page != -1 {
                Button {
                    Task {
                        await viewModel.markRead(chapters: [chapter])
                    }
                } label: {
                    Label(NSLocalizedString("MARK_READ"), systemImage: "checkmark.circle")
                }
            }
            if !last && !secondSection {
                let previousRange = viewModel.chapterSortAscending ? 0..<index : index + 1..<viewModel.chapters.count
                Menu(NSLocalizedString("MARK_PREVIOUS")) {
                    Button {
                        let chapters = [AidokuRunner.Chapter](viewModel.chapters[previousRange])
                        Task {
                            await viewModel.markRead(chapters: chapters)
                        }
                    } label: {
                        Label(NSLocalizedString("READ"), systemImage: "checkmark.circle")
                    }
                    Button {
                        let chapters = [AidokuRunner.Chapter](viewModel.chapters[previousRange])
                        Task {
                            await viewModel.markUnread(chapters: chapters)
                        }
                    } label: {
                        Label(NSLocalizedString("UNREAD"), systemImage: "minus.circle")
                    }
                }
            }
        }

        Section {
            if viewModel.manga.isLocal() {
                // if the chapter is from the local source, add a button to remove it instead of download
                Button(role: .destructive) {
                    Task {
                        await LocalFileManager.shared.removeChapter(
                            mangaId: viewModel.manga.key,
                            chapterId: chapter.key
                        )
                        if let index = viewModel.chapters.firstIndex(of: chapter) {
                            withAnimation {
                                _ = viewModel.chapters.remove(at: index)
                            }
                        }
                    }
                } label: {
                    Label(NSLocalizedString("REMOVE"), systemImage: "trash")
                }
            } else {
                // a failed download leaves a partial chapter on disk, so it is removable in the same
                // way a complete one is; it keeps the download button as well, which retries it
                if downloadStatus == .finished || downloadStatus == .failed {
                    Button(role: .destructive) {
                        Task {
                            await DownloadManager.shared.delete(chapters: [identifier])
                        }
                    } label: {
                        Label(NSLocalizedString("REMOVE_DOWNLOAD"), systemImage: "trash")
                    }
                } else if downloadStatus == .downloading {
                    Button {
                        Task {
                            await DownloadManager.shared.cancelDownload(for: identifier)
                        }
                    } label: {
                        Label(NSLocalizedString("CANCEL_DOWNLOAD"), systemImage: "xmark")
                    }
                }
            }
        }
    }

    @ContentBuilder
    var rightNavbarButton: some View {
        RightNavbarButton(
            viewModel: viewModel,
            refreshController: refreshController,
            markAllRead: {
                let chapters = viewModel.listedChapters
                // only show loading indicator for a larger number of chapters
                if chapters.count > 100 {
                    showLoadingIndicator()
                }
                Task {
                    await viewModel.markRead(chapters: chapters)
                    hideLoadingIndicator()
                }
            },
            markAllUnread: {
                let chapters = viewModel.listedChapters
                if chapters.count > 100 {
                    showLoadingIndicator()
                }
                Task {
                    await viewModel.markUnread(chapters: chapters)
                    hideLoadingIndicator()
                }
            },
            downloadAll: {
                downloadChapters(unread: false)
            },
            downloadUnread: { limit in
                downloadChapters(unread: true, limit: limit)
            },
            editCategories: {
#if os(macOS)
                path.present(MacCategorySelectView(manga: viewModel.manga))
#else
                path.present(
                    UINavigationController(
                        rootViewController: CategorySelectViewController(
                            manga: viewModel.manga
                        )
                    )
                )
#endif
            },
            migrate: {
#if os(macOS)
                // TODO(macOS-port): migration flow (MigrateSelectDestinationView) is not ported yet.
#else
                let migrateView = MigrateSelectDestinationView(
                    selectedSeries: [viewModel.manga],
                    selectedSources: viewModel.source.flatMap { [$0.toInfo()] } ?? []
                )
                let viewController = SwiftUINavigationViewController(rootView: migrateView)
                path.present(viewController)
#endif
            },
            showShareSheet: showShareSheet(item:),
            removeDownloads: {
                showRemoveAllConfirm = true
            },
            editMode: $editMode
        ).equatable()
    }

    func downloadChapters(unread: Bool, limit: Int? = nil) {
        if AppSettings.downloads.downloadOnlyOnWifi.get(), Reachability.getConnectionType() != .wifi {
            showConnectionAlert = true
            return
        }

        Task {
            if unread {
                await DownloadManager.shared.downloadUnread(manga: viewModel.manga, limit: limit)
            } else {
                await DownloadManager.shared.downloadAll(manga: viewModel.manga)
            }
        }
    }
}

extension MangaView {
    @ContentBuilder
    var toolbarContentBase: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            rightNavbarButton
        }

        ToolbarItem(placement: .topBarLeading) {
            if editMode == .active {
                // the downloaded chapters section is selectable too, so it has to be counted here
                let selectableCount = viewModel.listedChapters.count
                let allSelected = selectedChapters.count == selectableCount
                Button {
                    if allSelected {
                        selectedChapters = Set()
                    } else {
                        selectedChapters = Set(viewModel.listedChapters.map { $0.key })
                    }
                } label: {
                    if allSelected {
                        Text(NSLocalizedString("DESELECT_ALL"))
                    } else {
                        Text(NSLocalizedString("SELECT_ALL"))
                    }
                }
                .disabled(selectableCount == 0)
            }
        }
    }

    @available(iOS 26.0, *)
    @ContentBuilder
    var toolbarContentiOS26: some ToolbarContent {
        toolbarContentBase

        if editMode == .active {
            ToolbarItem(placement: .bottomBar) {
                toolbarMarkMenu
            }

            ToolbarSpacer(.flexible, placement: .bottomBar)

            if !viewModel.manga.isLocal() {
                ToolbarItem(placement: .bottomBar) {
                    toolbarDownloadButton
                }
            }
        }
    }

    var toolbar: some View {
        HStack {
            toolbarMarkMenu

            Spacer()

            toolbarDownloadButton
        }
    }

    var toolbarMarkMenu: some View {
        Menu(NSLocalizedString("MARK")) {
            let title = if selectedChapters.count == 1 {
                NSLocalizedString("1_CHAPTER")
            } else {
                String(format: NSLocalizedString("%i_CHAPTERS"), selectedChapters.count)
            }
            Section(title) {
                Button {
                    let markChapters = viewModel.chapters(forKeys: selectedChapters)
                    Task {
                        await viewModel.markUnread(chapters: markChapters)
                    }
                    withAnimation {
                        editMode = .inactive
                    }
                } label: {
                    Label(NSLocalizedString("UNREAD"), systemImage: "minus.circle")
                }
                Button {
                    let markChapters = viewModel.chapters(forKeys: selectedChapters)
                    Task {
                        await viewModel.markRead(chapters: markChapters)
                    }
                    withAnimation {
                        editMode = .inactive
                    }
                } label: {
                    Label(NSLocalizedString("READ"), systemImage: "checkmark.circle")
                }
            }
        }
        .disabled(selectedChapters.isEmpty)
    }

    @ContentBuilder
    var toolbarDownloadButton: some View {
        let allChaptersQueued = !selectedChapters.contains(where: {
            viewModel.downloadStatus[$0] != .queued
        })
        let allChaptersDownloaded = !selectedChapters.contains(where: {
            viewModel.downloadStatus[$0] != .finished
        })
        if !selectedChapters.isEmpty && allChaptersQueued {
            Button(NSLocalizedString("CANCEL")) {
                Task { [selectedChapters] in
                    await DownloadManager.shared.cancelDownloads(for: selectedChapters.map {
                        .init(
                            sourceKey: viewModel.manga.sourceKey,
                            mangaKey: viewModel.manga.key,
                            chapterKey: $0
                        )
                    })
                }
                withAnimation {
                    editMode = .inactive
                }
            }
        } else if !selectedChapters.isEmpty && allChaptersDownloaded {
            Button(NSLocalizedString("REMOVE")) {
                showRemoveSelectedConfirm = true
            }
        } else {
            Button(NSLocalizedString("DOWNLOAD")) {
                let downloadChapters = (viewModel.manga.chapters ?? viewModel.chapters)
                    .filter { chapter in
                        let isSelected = selectedChapters.contains(chapter.key)
                        guard isSelected else { return false }
                        let isDownloaded = viewModel.downloadStatus[chapter.key] == .finished
                        let isDownloading = viewModel.downloadStatus[chapter.key] == .downloading
                        let isQueued = viewModel.downloadStatus[chapter.key] == .queued
                        guard !isDownloaded, !isDownloading, !isQueued else { return false }
                        return true
                    }
                    .reversed()

                let downloadOnlyOnWifi = AppSettings.downloads.downloadOnlyOnWifi.get()
                if
                    downloadOnlyOnWifi && Reachability.getConnectionType() == .wifi
                        || !downloadOnlyOnWifi
                {
                    Task {
                        await DownloadManager.shared.download(
                            manga: viewModel.manga,
                            chapters: Array(downloadChapters)
                        )
                    }
                } else {
                    showConnectionAlert = true
                }
                withAnimation {
                    editMode = .inactive
                }
            }
            .disabled(viewModel.source == nil || viewModel.manga.isLocal() || selectedChapters.isEmpty)
        }
    }
}

extension MangaView {
    func showShareSheet(chapter: AidokuRunner.Chapter) {
        if viewModel.downloadStatus[chapter.key] == .finished {
            Task {
                let identifier = ChapterIdentifier(
                    sourceKey: viewModel.manga.sourceKey,
                    mangaKey: viewModel.manga.key,
                    chapterKey: chapter.key
                )
                if let url = await DownloadManager.shared.getCompressedFile(for: identifier) {
                    showShareSheet(item: url)
                }
            }
        } else if let url = chapter.url {
            showShareSheet(item: url)
        }
    }

#if os(macOS)
    /// Same chapter list the iOS reader cover builds.
    func readerManga(for chapter: AidokuRunner.Chapter) -> AidokuRunner.Manga {
        var mangaWithFilteredChapters = viewModel.manga
        // chapters that are only downloaded are read in order with each other
        let chapters = if viewModel.otherDownloadedChapters.contains(chapter) {
            viewModel.otherDownloadedChapters
        } else {
            viewModel.chapters
        }
        mangaWithFilteredChapters.chapters = if viewModel.chapterSortAscending {
            chapters.reversed()
        } else {
            chapters
        }
        return mangaWithFilteredChapters
    }
#endif

    func showShareSheet(item: Any) {
#if os(macOS)
        PlatformShare.share(items: [item])
#else
        let activityViewController = UIActivityViewController(
            activityItems: [item],
            applicationActivities: nil
        )
        guard let sourceView = path.rootViewController?.view else { return }
        activityViewController.popoverPresentationController?.sourceView = sourceView
        // manually positioned in top right of screen, near the right navigation bar button
        activityViewController.popoverPresentationController?.sourceRect = CGRect(
            x: sourceView.bounds.width - 30,
            y: 60,
            width: 0,
            height: 0
        )
        path.present(activityViewController)
#endif
    }

    func showLoadingIndicator() {
        UIApplication.shared.appDelegate?.showLoadingIndicator()
    }

    func hideLoadingIndicator() {
        Task {
            await UIApplication.shared.appDelegate?.hideLoadingIndicator()
        }
    }
}

private struct ChapterCellView<T: View>: View, Equatable {
    let source: AidokuRunner.Source?
    let sourceKey: String
    let chapter: AidokuRunner.Chapter
    let read: Bool
    let page: Int?
    let downloadStatus: DownloadStatus
    let downloadProgress: Float?
    let displayMode: ChapterTitleDisplayMode
    let isEditing: Bool

    var onPressed: (() -> Void)?
    var contextMenu: (() -> T)?

    private var locked: Bool {
        chapter.locked && !(downloadStatus == .finished)
    }

    var body: some View {
        let view = HStack {
            ChapterTableCell(
                source: source,
                sourceKey: sourceKey,
                chapter: chapter,
                read: read,
                page: page,
                downloadStatus: downloadStatus,
                downloadProgress: downloadProgress,
                displayMode: displayMode
            )
        }
        if isEditing {
            view
        } else {
            Button {
                onPressed?()
            } label: {
                view
            }
            .tint(.primary)
#if os(macOS)
            // macOS buttons default to a bordered bezel; rows should look like list rows
            .buttonStyle(.plain)
#endif
            .contextMenu {
                if !locked {
                    contextMenu?()
                }
            }
        }
    }

    static nonisolated func == (lhs: ChapterCellView<T>, rhs: ChapterCellView<T>) -> Bool {
        lhs.chapter == rhs.chapter
            && lhs.read == rhs.read
            && lhs.page == rhs.page
            && lhs.downloadStatus == rhs.downloadStatus
            && lhs.downloadProgress == rhs.downloadProgress
            && lhs.displayMode == rhs.displayMode
            && lhs.isEditing == rhs.isEditing
    }
}

private struct RightNavbarButton: View, Equatable {
    private let bookmarked: Bool
    private let hasCategories: Bool
    private let url: URL?
    private let hasDownloads: Bool
    private let canDownload: Bool
    private let isEditing: Bool
    private let refresh: () async -> Void

    let markAllRead: () -> Void
    let markAllUnread: () -> Void
    let downloadAll: () -> Void
    let downloadUnread: (Int?) -> Void
    let editCategories: () -> Void
    let migrate: () -> Void
    let showShareSheet: (URL) -> Void
    let removeDownloads: () -> Void

    @Binding var editMode: EditMode

    init(
        viewModel: MangaView.ViewModel,
        refreshController: RefreshController,
        markAllRead: @escaping () -> Void,
        markAllUnread: @escaping () -> Void,
        downloadAll: @escaping () -> Void,
        downloadUnread: @escaping (Int?) -> Void,
        editCategories: @escaping () -> Void,
        migrate: @escaping () -> Void,
        showShareSheet: @escaping (URL) -> Void,
        removeDownloads: @escaping () -> Void,
        editMode: Binding<EditMode>
    ) {
        self.bookmarked = viewModel.bookmarked
        self.hasCategories = viewModel.hasCategories
        self.url = viewModel.manga.url
        self.hasDownloads = viewModel.downloadStatus.contains(where: { $0.value == .finished || $0.value == .failed })
        self.canDownload = viewModel.source != nil
            && !viewModel.manga.isLocal()
            && !(viewModel.manga.chapters?.isEmpty ?? true)
        self.refresh = refreshController.refresh

        self.markAllRead = markAllRead
        self.markAllUnread = markAllUnread
        self.downloadAll = downloadAll
        self.downloadUnread = downloadUnread
        self.editCategories = editCategories
        self.migrate = migrate
        self.showShareSheet = showShareSheet
        self.removeDownloads = removeDownloads

        self.isEditing = editMode.wrappedValue == .active
        self._editMode = editMode
    }

    var body: some View {
        if editMode == .inactive {
            Menu {
                if let url {
                    Section {
                        Button {
                            showShareSheet(url)
                        } label: {
                            Label(NSLocalizedString("SHARE"), systemImage: "square.and.arrow.up")
                        }
                    }
                }

                Section {
                    Menu(NSLocalizedString("MARK_ALL")) {
                        Button {
                            markAllRead()
                        } label: {
                            Label(NSLocalizedString("READ"), systemImage: "checkmark.circle")
                        }
                        Button {
                            markAllUnread()
                        } label: {
                            Label(NSLocalizedString("UNREAD"), systemImage: "minus.circle")
                        }
                    }
                    if canDownload {
                        Menu {
                            Button(NSLocalizedString("NEXT_UNREAD")) {
                                downloadUnread(1)
                            }
                            ForEach([5, 10], id: \.self) { limit in
                                Button(String(format: NSLocalizedString("NEXT_%i_UNREAD"), limit)) {
                                    downloadUnread(limit)
                                }
                            }
                            Button(NSLocalizedString("UNREAD")) {
                                downloadUnread(nil)
                            }
                            Button(NSLocalizedString("ALL")) {
                                downloadAll()
                            }
                        } label: {
                            Label(NSLocalizedString("DOWNLOAD"), systemImage: "arrow.down.circle")
                        }
                    }
                    Button {
                        withAnimation {
                            editMode = .active
                        }
                    } label: {
                        Label(NSLocalizedString("SELECT_CHAPTERS"), systemImage: "checkmark.circle")
                    }
                    if bookmarked {
                        if hasCategories {
                            Button {
                                editCategories()
                            } label: {
                                Label(NSLocalizedString("EDIT_CATEGORIES"), systemImage: "folder.badge.gearshape")
                            }
                        }
                        Button {
                            migrate()
                        } label: {
                            Label(NSLocalizedString("MIGRATE"), systemImage: "arrow.left.arrow.right")
                        }
                        if #available(iOS 18.0, *) { // only for system versions supporting swipe down to dismiss
                            Button {
                                Task {
                                    await refresh()
                                }
                            } label: {
                                Label(NSLocalizedString("REFRESH_DETAILS"), systemImage: "arrow.clockwise")
                            }
                        }
                    }
                }

                if hasDownloads {
                    Section {
                        Button(role: .destructive) {
                            removeDownloads()
                        } label: {
                            Label(
                                NSLocalizedString("REMOVE_ALL_DOWNLOADS"),
                                systemImage: "trash"
                            )
                        }
                    }
                }
            } label: {
                MoreIcon()
            }
        } else {
            DoneButton {
                withAnimation {
                    editMode = .inactive
                }
            }
        }

    }

    static nonisolated func == (lhs: RightNavbarButton, rhs: RightNavbarButton) -> Bool {
        lhs.bookmarked == rhs.bookmarked
            && lhs.hasCategories == rhs.hasCategories
            && lhs.url == rhs.url
            && lhs.hasDownloads == rhs.hasDownloads
            && lhs.canDownload == rhs.canDownload
            && lhs.isEditing == rhs.isEditing
    }
}

#if os(macOS)
/// macOS has no pull-to-refresh control; programmatic refreshes call the view model directly.
@MainActor
private class RefreshController: ObservableObject {
    var action: (() async -> Void)?

    func refresh() {
        Task { await action?() }
    }
}
#else
// hack for programmatically starting the refresh control from swiftui
@MainActor
private class RefreshController: ObservableObject {
    weak var list: UIScrollView?

    func refresh() {
        guard let list, let refreshControl = list.refreshControl else { return }
        if #available(iOS 17.4, *) {
            list.stopScrollingAndZooming() // fixes not scrolling down after refresh finishes
        }
        list.setContentOffset(CGPoint(x: 0, y: -list.safeAreaInsets.top - refreshControl.frame.height), animated: true)
        refreshControl.beginRefreshing()
        refreshControl.sendActions(for: .valueChanged)
    }
}
#endif
