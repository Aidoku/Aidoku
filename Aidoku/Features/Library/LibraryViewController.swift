//
//  LibraryViewController.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 7/23/22.
//

import UIKit
import LocalAuthentication
import SwiftUI
import AidokuRunner

class LibraryViewController: OldMangaCollectionViewController {
    let viewModel = LibraryViewModel()

    // MARK: Bar Buttons
    private lazy var downloadBarButton = makeBarButton(
        systemName: "square.and.arrow.down",
        action: #selector(openDownloadQueue),
        titleKey: "DOWNLOAD_QUEUE",
        sharesBackground: false
    )
    private lazy var lockBarButton = makeBarButton(
        systemName: locked ? "lock" : "lock.open",
        action: #selector(performToggleLock),
        titleKey: "TOGGLE_LOCK"
    )
    private lazy var moreBarButton =  makeBarButton(
        systemName: "ellipsis",
        action: nil,
        titleKey: "MORE_BARBUTTON"
    )
    private lazy var mangaUpdatesButton = makeBarButton(
        systemName: "bell",
        action: #selector(openMangaUpdates),
        titleKey: "MANGA_UPDATES",
        sharesBackground: false
    )

    private func makeBarButton(systemName: String? = nil, action: Selector?, titleKey: String, sharesBackground: Bool = true) -> UIBarButtonItem {
        let item = UIBarButtonItem(
            image: systemName.flatMap { UIImage(systemName: $0) },
            style: .plain,
            target: self,
            action: action
        )
        item.title = NSLocalizedString(titleKey)
        if #available(iOS 26.0, *), !sharesBackground {
            item.sharesBackground = false
        }
        return item
    }

    private lazy var refreshControl = UIRefreshControl()
    private lazy var emptyStackView = EmptyPageStackView()
    private lazy var lockedStackView = LockedPageStackView()

    private lazy var locked = viewModel.isCategoryLocked()
    private var ignoreOptionChange = false
    private var lastSearch: String?
    private var recoveryTask: Task<Void, Never>?

    private let libraryUndoManager = UndoManager()
    override var undoManager: UndoManager { libraryUndoManager }
    override var canBecomeFirstResponder: Bool { true }

    override var usesListLayout: Bool {
        get {
            AppSettings.library.listView.get()
        }
        set {
            AppSettings.library.listView.set(newValue)
        }
    }

    override init() {
        super.init()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.isToolbarHidden = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        // fix refresh control snapping height
        refreshControl.didMoveToSuperview()

        // hack to show search bar on initial presentation
        if !navigationItem.hidesSearchBarWhenScrolling {
            navigationItem.hidesSearchBarWhenScrolling = true
        }

        becomeFirstResponder()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        // load stored download queue state on first load
        Task {
            await SourceManager.shared.waitForSourcesLoad() // make sure sources are loaded first
            await DownloadManager.shared.loadQueueState()
        }
    }

    override func configure() {
        super.configure()

        title = NSLocalizedString("LIBRARY")

        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.hidesSearchBarWhenScrolling = false

        collectionView.keyboardDismissMode = .onDrag

        // search controller
        let searchController = UISearchController(searchResultsController: nil)
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = viewModel.currentCategory == nil
            ? NSLocalizedString("LIBRARY_SEARCH")
            : NSLocalizedString("CATEGORY_SEARCH")
        navigationItem.searchController = searchController

        // navbar buttons
        updateMoreMenu()

        // toolbar buttons (editing)
        let deleteButton = UIBarButtonItem(
            title: nil,
            style: .plain,
            target: self,
            action: #selector(removeSelectedFromLibrary)
        )
        deleteButton.image = UIImage(systemName: "trash")
        if #unavailable(iOS 26.0) {
            deleteButton.tintColor = .systemRed
        }

        let addButton = UIBarButtonItem(
            title: nil,
            style: .plain,
            target: self,
            action: #selector(addSelectedToCategories)
        )
        addButton.image = UIImage(systemName: "folder.badge.plus")

        toolbarItems = [
            deleteButton,
            UIBarButtonItem(systemItem: .flexibleSpace),
            addButton
        ]

        // pull to refresh
        refreshControl.addTarget(self, action: #selector(updateLibraryRefresh(refreshControl:)), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        collectionView.allowsMultipleSelection = !ProcessInfo.processInfo.isMacCatalystApp
        collectionView.allowsSelectionDuringEditing = true

        // header view
        let registration = UICollectionView.SupplementaryRegistration<LibraryCategorySelectionHeader>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] header, _, _ in
            guard let self, header.options.isEmpty else { return }

            header.delegate = self
            var options: [LibraryCategorySelectionHeader.Section] = []
            if AppSettings.library.showUncategorizedCategory.get() {
                options.append(.init(options: [NSLocalizedString("ALL"), NSLocalizedString("UNCATEGORIZED")]))
            } else {
                options.append(.init(options: [NSLocalizedString("ALL")]))
            }
            if !viewModel.categories.isEmpty {
                options.append(.init(title: NSLocalizedString("CATEGORIES"), options: viewModel.categories))
            }
            if !viewModel.filterGroups.isEmpty {
                options.append(.init(title: NSLocalizedString("FILTER_GROUPS"), options: viewModel.filterGroups.map { $0.title }))
            }
            header.options = options
            if let currentCategory = viewModel.currentCategory {
                if let index = viewModel.categories.firstIndex(of: currentCategory) {
                    header.setSelectedOption(IndexPath(row: index, section: 1))
                } else if let index = viewModel.filterGroups.firstIndex(where: { $0.title == currentCategory }) {
                    header.setSelectedOption(IndexPath(row: index, section: viewModel.categories.isEmpty ? 1 : 2))
                } else if currentCategory.isEmpty {
                    header.setSelectedOption(.init(row: 1, section: 0))
                }
            }

            // load locked icons
            if AppSettings.library.lockLibrary.get() {
                let lockedCategories = AppSettings.library.lockedCategories.get()
                header.lockedOptions = [IndexPath(row: 0, section: 0)] + lockedCategories.compactMap { category -> IndexPath? in
                    if let index = self.viewModel.categories.firstIndex(of: category) {
                        return IndexPath(row: index, section: 1)
                    }
                    if let index = self.viewModel.filterGroups.firstIndex(where: { $0.title == category }) {
                        return IndexPath(row: index, section: self.viewModel.categories.isEmpty ? 1 : 2)
                    }
                    return nil
                }
            }
        }

        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            if kind == UICollectionView.elementKindSectionHeader {
                return collectionView.dequeueConfiguredReusableSupplementary(
                    using: registration,
                    for: indexPath
                )
            }
            return nil
        }

        // empty text view
        emptyStackView.isHidden = true
        view.addSubview(emptyStackView)

        // locked text view
        lockedStackView.isHidden = true
        lockedStackView.text = viewModel.currentCategory == nil
            ? NSLocalizedString("LIBRARY_LOCKED")
            : NSLocalizedString("CATEGORY_LOCKED")
        lockedStackView.buttonText = NSLocalizedString("VIEW_LIBRARY")
        lockedStackView.button.addTarget(self, action: #selector(performUnlock), for: .touchUpInside)
        view.addSubview(lockedStackView)

        emptyStackView.buttonText = NSLocalizedString("RETRY")
        emptyStackView.addButtonTarget(self, action: #selector(retryLibrary))
        retryLibrary()
    }

    @objc private func retryLibrary() {
        guard recoveryTask == nil else { return }
        recoveryTask = Task {
            defer { recoveryTask = nil }
            await reloadLibraryAndCategories()
            // Recheck an empty first snapshot once, including a store that was unavailable at launch.
            guard viewModel.loadFailed || viewModel.actuallyEmpty else { return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard viewModel.loadFailed || viewModel.actuallyEmpty else { return }
            CoreDataManager.shared.recoverLibraryStoreIfNeeded()
            await reloadLibraryAndCategories()
        }
    }

    private func reloadLibraryAndCategories() async {
        // load categories
        await viewModel.refreshCategories(skipDataLoad: true)
        // refresh header
        collectionView.collectionViewLayout = self.makeCollectionViewLayout()
        updateNavbarItems()

        // load library
        await viewModel.loadLibrary()
        updateEmptyStack()
        updateLockState()
    }

    override func constrain() {
        super.constrain()

        emptyStackView.translatesAutoresizingMaskIntoConstraints = false
        lockedStackView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            emptyStackView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyStackView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            lockedStackView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            lockedStackView.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    override func observe() {
        super.observe()

        registerLibraryNotifications()
        registerDownloadsNotifications()
        registerSettingsNotifications()
        registerHistoryNotifications()

        // lock library when moving to background
        addObserver(forName: UIApplication.willResignActiveNotification) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.locked = self.viewModel.isCategoryLocked()
                self.updateLockState()
            }
        }
    }

    private func registerDownloadsNotifications() {
        let checkNavbarDownloadButton: (Notification) -> Void = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                guard !self.isEditing else { return }
                let shouldShowButton = await DownloadManager.shared.hasQueuedDownloads()
                let index = self.navigationItem.rightBarButtonItems?.firstIndex(of: self.downloadBarButton)
                if shouldShowButton && index == nil {
                    // rightmost button
                    self.navigationItem.rightBarButtonItems?.insert(
                        self.downloadBarButton,
                        at: (self.navigationItem.rightBarButtonItems?.count ?? 1) - 1
                    )
                } else if !shouldShowButton, let index = index {
                    self.navigationItem.rightBarButtonItems?.remove(at: index)
                }
            }
        }
        addObserver(forName: .downloadsQueued, using: checkNavbarDownloadButton)
        addObserver(forName: .downloadCancelled, using: checkNavbarDownloadButton)
        addObserver(forName: .downloadsCancelled, using: checkNavbarDownloadButton)

        let updateDownloadCounts: (Notification) -> Void = { [weak self] notification in
            guard let self else { return }
            if let id = notification.object as? ChapterIdentifier {
                Task {
                    await self.viewModel.fetchDownloadCounts(for: id.mangaIdentifier)
                    self.updateDataSource()
                }
            } else if let id = notification.object as? MangaIdentifier {
                Task {
                    await self.viewModel.fetchDownloadCounts(for: id)
                    self.updateDataSource()
                }
            }
        }
        addObserver(forName: .downloadFinished) { notification in
            checkNavbarDownloadButton(notification)
            updateDownloadCounts(.init(name: .downloadFinished, object: (notification.object as? Download)?.mangaIdentifier))
        }
        addObserver(forName: .downloadRemoved, using: updateDownloadCounts)
        addObserver(forName: .downloadsRemoved, using: updateDownloadCounts)
    }

    private func registerLibraryNotifications() {
        for name in [
            CoreDataManager.libraryStoreRecovered,
            UIApplication.willEnterForegroundNotification,
            UIApplication.protectedDataDidBecomeAvailableNotification
        ] {
            addObserver(forName: name) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.viewModel.loadFailed || self.viewModel.actuallyEmpty else { return }
                    self.retryLibrary()
                }
            }
        }
        addObserver(forName: .updateLibrary) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.viewModel.reloadSettings()
                await self.viewModel.loadLibrary()
                self.updateEmptyStack()
                self.updateDataSource()
                self.updateMoreMenu()
                if #available(iOS 26.0, *) {
                    self.updateFilterMenuState()
                }
            }
        }
        addObserver(forName: .updateLibraryLock) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.locked = self.viewModel.isCategoryLocked()
                self.updateLockState()
            }
        }
        addObserver(forName: .updateCategories) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.refreshCategories()
                self.collectionView.collectionViewLayout = self.makeCollectionViewLayout()
                self.updateDataSource()
                if !self.isEditing {
                    self.updateToolbar() // show/hide add category button
                }
                self.updateHeaderCategories()
                // update lock state
                if AppSettings.library.lockLibrary.get() {
                    NotificationCenter.default.post(name: .updateLibraryLock, object: nil)
                }
            }
        }
        addObserver(forName: .updateMangaCategories) { [weak self] _ in
            guard let self, self.viewModel.currentCategory != nil else { return }
            Task { @MainActor in
                await self.viewModel.loadLibrary()
                self.updateDataSource()
            }
        }
        addObserver(forName: .updateManga) { [weak self] notification in
            guard let self, let id = notification.object as? MangaIdentifier else { return }
            Task {
                let libraryReloaded = if !AppSettings.general.incognitoMode.get() {
                    await self.viewModel.mangaOpened(mangaId: id)
                } else {
                    false
                }
                if !libraryReloaded {
                    if self.viewModel.sortMethod == .lastUpdated || self.viewModel.sortMethod == .lastChapter {
                        // if sorting by updated or last chapter, or pinning updated, we need to reload the library to update the order
                        await self.viewModel.loadLibrary()
                    } else {
                        // otherwise, just update the unread count (in case chapters were added)
                        await self.viewModel.fetchUnreads(for: id)
                    }
                }
                self.updateDataSource()
            }
        }
        addObserver(forName: .openedManga) { [weak self] notification in
            guard let self, let id = notification.object as? MangaIdentifier else { return }
            Task {
                await self.viewModel.mangaOpened(mangaId: id)
                self.updateDataSource()
            }
        }
        addObserver(forName: .filteredChapters) { [weak self] notification in
            guard let self, let id = notification.object as? MangaIdentifier else { return }
            Task {
                await self.viewModel.fetchUnreads(for: id)
                self.updateDataSource()
            }
        }
    }

    private func registerSettingsNotifications() {
        addObserver(forName: AppSettings.library.pinTitles.key) { [weak self] _ in
            guard let self else { return }
            self.viewModel.pinType = self.viewModel.getPinType()
            Task { @MainActor in
                await self.viewModel.loadLibrary()
                self.updateDataSource()
            }
        }
        addObserver(forName: AppSettings.library.unreadChapterBadges.key) { [weak self] _ in
            if AppSettings.library.unreadChapterBadges.get() {
                self?.viewModel.badgeType.insert(.unread)
            } else {
                self?.viewModel.badgeType.remove(.unread)
            }
            self?.reloadItems()
        }
        addObserver(forName: AppSettings.library.downloadedChapterBadges.key) { [weak self] _ in
            if AppSettings.library.downloadedChapterBadges.get() {
                self?.viewModel.badgeType.insert(.downloaded)
            } else {
                self?.viewModel.badgeType.remove(.downloaded)
            }
            self?.reloadItems()
        }
    }

    private func registerHistoryNotifications() {
        addObserver(forName: .updateHistory) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.fetchUnreads()
                if self.viewModel.pinType != .unread {
                    await self.viewModel.loadLibrary()
                }
                self.updateDataSource()
            }
        }
        addObserver(forName: .historyAdded) { [weak self] notification in
            guard let self, let chapters = notification.object as? [ChapterIdentifier] else { return }
            Task { @MainActor in
                let manga = Array(Set(chapters.map { MangaInfo(id: $0.mangaIdentifier) }))
                await self.viewModel.updateHistory(for: manga, read: true)
                self.updateDataSource()
            }
        }
        addObserver(forName: .historyRemoved) { [weak self] notification in
            guard let self else { return }
            Task { @MainActor in
                var manga: [MangaInfo] = []
                if let chapters = notification.object as? [ChapterIdentifier] {
                    manga = Array(Set(chapters.map { MangaInfo(id: $0.mangaIdentifier) }))
                } else if let mangaId = notification.object as? MangaIdentifier {
                    manga = [MangaInfo(id: mangaId)]
                }
                await self.viewModel.updateHistory(for: manga, read: false)
                self.updateDataSource()
            }
        }
        addObserver(forName: .historySet) { [weak self] notification in
            guard let self, let item = notification.object as? (chapterId: ChapterIdentifier, page: Int) else { return }
            Task { @MainActor in
                await self.viewModel.mangaRead(mangaId: item.chapterId.mangaIdentifier)
                self.updateDataSource()
            }
        }
    }

    // collection view layout with header
    override func makeCollectionViewLayout() -> UICollectionViewLayout {
        let layout = super.makeCollectionViewLayout()
        guard let layout = layout as? UICollectionViewCompositionalLayout else { return layout }

        let config = UICollectionViewCompositionalLayoutConfiguration()
        config.interSectionSpacing = layout.configuration.interSectionSpacing
        if !viewModel.categories.isEmpty || !viewModel.filterGroups.isEmpty {
            let globalHeader = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .absolute(40)
                ),
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            config.boundarySupplementaryItems = [globalHeader]
        }
        layout.configuration = config

        return layout
    }

    // cells with badges
    override func configure(cell: MangaGridCell, info: MangaInfo, indexPath: IndexPath) {
        super.configure(cell: cell, info: info, indexPath: indexPath)

        cell.badgeNumber = viewModel.badgeType.contains(.unread) ? info.unread : 0
        cell.badgeNumber2 = viewModel.badgeType.contains(.downloaded) ? info.downloads : 0

        cell.setEditing(self.isEditing, animated: false)
    }

    override func configure(cell: MangaListCell, info: MangaInfo, indexPath: IndexPath) {
        super.configure(cell: cell, info: info, indexPath: indexPath)

        cell.badgeNumber = viewModel.badgeType.contains(.unread) ? info.unread : 0
        cell.badgeNumber2 = viewModel.badgeType.contains(.downloaded) ? info.downloads : 0

        cell.setEditing(isEditing, animated: false)
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        updateNavbarItems()
        updateToolbar()

        if ProcessInfo.processInfo.isMacCatalystApp {
            collectionView.allowsMultipleSelection = editing
        }

        for cell in collectionView.visibleCells {
            if let cell = cell as? MangaGridCell {
                cell.setEditing(editing, animated: animated)
            } else if let cell = cell as? MangaListCell {
                cell.setEditing(editing, animated: animated)
            }
        }
    }
}

extension LibraryViewController {
    func updateNavbarItems() {
        if isEditing {
            let allItemsSelected = collectionView.indexPathsForSelectedItems?.count ?? 0 == dataSource.snapshot().itemIdentifiers.count
            navigationItem.leftBarButtonItem = if allItemsSelected {
                makeBarButton(
                    action: #selector(deselectAllItems),
                    titleKey: "DESELECT_ALL"
                )
            } else {
                makeBarButton(
                    action: #selector(selectAllItems),
                    titleKey: "SELECT_ALL"
                )
            }
            navigationItem.rightBarButtonItems = [UIBarButtonItem(
                barButtonSystemItem: .done,
                target: self,
                action: #selector(stopEditing)
            )]
        } else {
            var items: [UIBarButtonItem] = [moreBarButton]
            if viewModel.isCategoryLocked() {
                items.append(lockBarButton)
            }
            items.append(mangaUpdatesButton)
            navigationItem.rightBarButtonItems = items
            navigationItem.leftBarButtonItem = nil
            Task { @MainActor in
                if await DownloadManager.shared.hasQueuedDownloads() {
                    let index = (navigationItem.rightBarButtonItems?.count ?? 1) - 1
                    guard !(navigationItem.rightBarButtonItems?.contains(downloadBarButton) ?? true) else { return }
                    navigationItem.rightBarButtonItems?.insert(
                        downloadBarButton,
                        at: index
                    )
                }
            }
        }
    }

    func updateToolbar() {
        if isEditing {
            // show toolbar
            if navigationController?.isToolbarHidden ?? false {
                UIView.animate(withDuration: CATransaction.animationDuration()) {
                    self.navigationController?.isToolbarHidden = false
                    self.navigationController?.toolbar.alpha = 1
                    if #available(iOS 26.0, *) {
                        // hide tab bar on iOS 26 (it covers the toolbar)
                        (self.tabBarController as? TabBarController)?.setTabBarHidden(true)
                    }
                }
            }
            // show add to category button if categories exist
            if viewModel.categories.isEmpty {
                if #available(iOS 16.0, *) {
                    toolbarItems?.last?.isHidden = true
                } else {
                    toolbarItems?.last?.image = nil
                }
            } else {
                if !self.viewModel.categories.isEmpty {
                    if #available(iOS 16.0, *) {
                        toolbarItems?.last?.isHidden = false
                    } else {
                        toolbarItems?.last?.image = UIImage(systemName: "folder.badge.plus")
                    }
                }
            }
            // enable items
            let hasSelectedItems = !(collectionView.indexPathsForSelectedItems?.isEmpty ?? true)
            toolbarItems?.first?.isEnabled = hasSelectedItems
            toolbarItems?.last?.isEnabled = hasSelectedItems
        } else if !(self.navigationController?.isToolbarHidden ?? true) {
            // fade out toolbar
            UIView.animate(withDuration: CATransaction.animationDuration()) {
                self.navigationController?.toolbar.alpha = 0
                if #available(iOS 26.0, *) {
                    // reshow tab bar on iOS 26
                    (self.tabBarController as? TabBarController)?.setTabBarHidden(false)
                }
            } completion: { _ in
                self.navigationController?.isToolbarHidden = true
            }
        }
    }

    // updates library empty message
    // should be called when category changes and when library loads initially
    func updateEmptyStack() {
        emptyStackView.showsButton = viewModel.loadFailed
        if viewModel.loadFailed {
            emptyStackView.imageSystemName = "exclamationmark.triangle"
            emptyStackView.title = NSLocalizedString("LIBRARY_LOAD_FAILED")
            emptyStackView.text = nil
            return
        }
        emptyStackView.imageSystemName = "books.vertical.fill"
        emptyStackView.title = viewModel.currentCategory == nil
            ? NSLocalizedString("LIBRARY_EMPTY")
            : NSLocalizedString("CATEGORY_EMPTY")
        emptyStackView.text = viewModel.actuallyEmpty
            ? NSLocalizedString("LIBRARY_ADD_CONTENT")
            : NSLocalizedString("LIBRARY_ADJUST_FILTERS")

        navigationItem.searchController?.searchBar.placeholder = viewModel.currentCategory == nil
            ? NSLocalizedString("LIBRARY_SEARCH")
            : NSLocalizedString("CATEGORY_SEARCH")
    }

    @objc func stopEditing() {
        setEditing(false, animated: true)
        deselectAllItems()
    }

    @objc func selectAllItems() {
        for item in dataSource.snapshot().itemIdentifiers {
            if let indexPath = dataSource.indexPath(for: item) {
                collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
            }
        }
        updateNavbarItems()
        updateToolbar()
        reloadItems()
    }

    @objc func deselectAllItems() {
        for item in dataSource.snapshot().itemIdentifiers {
            if let indexPath = dataSource.indexPath(for: item) {
                collectionView.deselectItem(at: indexPath, animated: false)
            }
        }
        updateNavbarItems()
        updateToolbar()
        reloadItems()
    }

    @objc func updateLibraryRefresh(refreshControl: UIRefreshControl? = nil) {
        let isBlockedByNoWifi = AppSettings.library.updateOnlyOnWifi.get() && Reachability.getConnectionType() != .wifi

        Task {
            // delay hiding refresh control to avoid buggy animation
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            refreshControl?.endRefreshing()

            if isBlockedByNoWifi {
                self.presentAlert(
                    title: NSLocalizedString("REFRESH_NO_WIFI"),
                    message: NSLocalizedString("REFRESH_NO_WIFI_TEXT"),
                    actions: [
                        UIAlertAction(title: NSLocalizedString("OK"), style: .cancel),
                        UIAlertAction(title: NSLocalizedString("REFRESH_ANYWAYS"), style: .default) { _ in
                            Task {
                                await MangaManager.shared.backgroundRefreshLibrary(
                                    category: self.viewModel.isInRealCategory ? self.viewModel.currentCategory : nil,
                                    skipReachabilityCheck: true
                                )
                            }
                        }
                    ]
                )
            }
        }

        // trigger library refresh
        guard !isBlockedByNoWifi else { return }
        Task {
            await MangaManager.shared.backgroundRefreshLibrary(
                category: viewModel.isInRealCategory ? viewModel.currentCategory : nil
            )
        }
    }

    @objc func openDownloadQueue() {
        let viewController = UIHostingController(rootView: DownloadQueueView())
        viewController.navigationItem.largeTitleDisplayMode = .never
        viewController.navigationItem.title = NSLocalizedString("DOWNLOAD_QUEUE")
        if #available(iOS 26.0, *) {
            viewController.preferredTransition = .zoom { _ in
                self.downloadBarButton
            }
        }
        viewController.modalPresentationStyle = .pageSheet
        present(viewController, animated: true)
    }

    @objc func openMangaUpdates() {
        let path = NavigationCoordinator(rootViewController: self)
        let viewController = UIHostingController(rootView: MangaUpdatesView().environmentObject(path))
        viewController.navigationItem.largeTitleDisplayMode = .never
        viewController.navigationItem.title = NSLocalizedString("MANGA_UPDATES")
        navigationController?.pushViewController(viewController, animated: true)
    }

    @objc func removeSelectedFromLibrary() {
        let inCategory = viewModel.isInRealCategory
        let selectedItems = collectionView.indexPathsForSelectedItems ?? []
        confirmAction(
            actions: inCategory ? [
                UIAlertAction(
                    title: NSLocalizedString("REMOVE_FROM_CATEGORY"),
                    style: .destructive
                ) { _ in
                    Task {
                        let identifiers = selectedItems.compactMap { self.dataSource.itemIdentifier(for: $0) }
                        await self.removeFromCategory(mangaInfo: identifiers)?.value
                        self.updateNavbarItems()
                        self.updateToolbar()
                    }
                }
            ] : [],
            continueActionName: NSLocalizedString("REMOVE_FROM_LIBRARY"),
            sourceItem: toolbarItems?.first
        ) {
            Task {
                let identifiers = selectedItems.compactMap { self.dataSource.itemIdentifier(for: $0) }
                await self.removeFromLibrary(mangaInfo: identifiers)?.value
                self.updateNavbarItems()
                self.updateToolbar()
            }
        }
    }

    @objc func addSelectedToCategories() {
        let manga = (collectionView.indexPathsForSelectedItems ?? []).compactMap {
            dataSource.itemIdentifier(for: $0)
        }
        present(
            UINavigationController(rootViewController: AddToCategoryViewController(
                manga: manga,
                disabledCategories: viewModel.isInRealCategory ? [viewModel.currentCategory!] : []
            )),
            animated: true
        )
    }
}

// MARK: - Data Source Updating
extension LibraryViewController {
    func clearDataSource() {
        let snapshot = NSDiffableDataSourceSnapshot<Section, MangaInfo>()
        dataSource.apply(snapshot)
    }

    func updateDataSource() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, MangaInfo>()

        if !locked {
            if !viewModel.pinnedManga.isEmpty {
                snapshot.appendSections(Section.allCases)
                snapshot.appendItems(viewModel.pinnedManga, toSection: .pinned)
            } else {
                snapshot.appendSections([.regular])
            }

            snapshot.appendItems(viewModel.manga, toSection: .regular)
        }

        dataSource.apply(snapshot)

        // handle empty library or category
        if navigationItem.searchController?.searchBar.text?.isEmpty ?? true {
            if snapshot.numberOfItems == 0 { updateEmptyStack() }
            emptyStackView.isHidden = snapshot.numberOfItems != 0
        }
        collectionView.isScrollEnabled = emptyStackView.isHidden && lockedStackView.isHidden
        collectionView.refreshControl = collectionView.isScrollEnabled ? refreshControl : nil
    }

    func reloadItems() {
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot)
    }
}

// MARK: - Locking
extension LibraryViewController {
    func lock() {
        locked = true
        updateLockState()
    }

    func unlock() {
        locked = false
        updateLockState()
    }

    func attemptUnlock() async {
        do {
            let success = try await LAContext().evaluatePolicy(
                .defaultPolicy,
                localizedReason: NSLocalizedString("AUTH_FOR_LIBRARY")
            )
            guard success else { return }
        } catch {
            // The error is displayed to users, so we can ignore it.
            return
        }

        unlock()
    }

    @objc func performUnlock() {
        Task {
            await attemptUnlock()
        }
    }

    @objc func performToggleLock() {
        Task {
            if locked {
                await attemptUnlock()
            } else {
                lock()
            }
        }
    }

    func updateLockState() {
        if locked {
            // only update if lock view not already showing
            if emptyStackView.alpha != 0 {
                collectionView.isScrollEnabled = false
                emptyStackView.alpha = 0
                lockedStackView.alpha = 0
                lockedStackView.isHidden = false
                UIView.animate(withDuration: CATransaction.animationDuration()) {
                    self.lockedStackView.alpha = 1
                }
            }
        } else {
            collectionView.isScrollEnabled = emptyStackView.isHidden
            lockedStackView.isHidden = true
            UIView.animate(withDuration: CATransaction.animationDuration()) {
                self.emptyStackView.alpha = 1
            }
        }
        lockBarButton.image = UIImage(systemName: locked ? "lock" : "lock.open")

        lockedStackView.text = viewModel.currentCategory == nil
            ? NSLocalizedString("LIBRARY_LOCKED")
            : NSLocalizedString("CATEGORY_LOCKED")

        updateNavbarLock()
        updateHeaderLockIcons()
        updateDataSource()
    }

    func updateNavbarLock() {
        guard !isEditing else { return }
        let shouldShowLockIcon = viewModel.isCategoryLocked()
        let index = navigationItem.rightBarButtonItems?.firstIndex(of: lockBarButton)
        if shouldShowLockIcon && index == nil {
            if navigationItem.rightBarButtonItems?.count ?? 0 == 0 {
                navigationItem.rightBarButtonItems = [lockBarButton]
            } else {
                navigationItem.rightBarButtonItems?.insert(lockBarButton, at: 1)
            }
        } else if !shouldShowLockIcon, let index {
            navigationItem.rightBarButtonItems?.remove(at: index)
        }
    }

    func updateHeaderLockIcons() {
        guard let header = (collectionView.supplementaryView(
            forElementKind: UICollectionView.elementKindSectionHeader, at: IndexPath(index: 0)
        ) as? LibraryCategorySelectionHeader) else {
            return
        }
        if AppSettings.library.lockLibrary.get() {
            let lockedCategories = AppSettings.library.lockedCategories.get()
            header.lockedOptions = [IndexPath(row: 0, section: 0)] + lockedCategories.compactMap { category -> IndexPath? in
                if let index = self.viewModel.categories.firstIndex(of: category) {
                    return IndexPath(row: index, section: 1)
                }
                if let index = self.viewModel.filterGroups.firstIndex(where: { $0.title == category }) {
                    return IndexPath(row: index, section: self.viewModel.categories.isEmpty ? 1 : 2)
                }
                return nil
            }
        } else {
            header.lockedOptions = []
        }
    }

    // update category options in header
    func updateHeaderCategories() {
        guard let header = (collectionView.supplementaryView(
            forElementKind: UICollectionView.elementKindSectionHeader, at: IndexPath(index: 0)
        ) as? LibraryCategorySelectionHeader) else {
            return
        }

        ignoreOptionChange = true
        defer { ignoreOptionChange = false }

        var options: [LibraryCategorySelectionHeader.Section] = []
        if AppSettings.library.showUncategorizedCategory.get() {
            options.append(.init(options: [NSLocalizedString("ALL"), NSLocalizedString("UNCATEGORIZED")]))
        } else {
            options.append(.init(options: [NSLocalizedString("ALL")]))
        }
        if !viewModel.categories.isEmpty {
            options.append(.init(title: NSLocalizedString("CATEGORIES"), options: viewModel.categories))
        }
        if !viewModel.filterGroups.isEmpty {
            options.append(.init(title: NSLocalizedString("FILTER_GROUPS"), options: viewModel.filterGroups.map { $0.title }))
        }
        header.options = options

        if let currentCategory = viewModel.currentCategory {
            if let index = viewModel.categories.firstIndex(of: currentCategory) {
                header.setSelectedOption(IndexPath(row: index, section: 1))
            } else if let index = viewModel.filterGroups.firstIndex(where: { $0.title == currentCategory }) {
                header.setSelectedOption(IndexPath(row: index, section: viewModel.categories.isEmpty ? 1 : 2))
            } else if currentCategory.isEmpty {
                header.setSelectedOption(.init(row: 1, section: 0))
            }
        } else {
            header.setSelectedOption(.init(row: 0, section: 0))
        }
    }
}

// MARK: - Sorting and Filtering
extension LibraryViewController {
    func setSort(method: LibraryViewModel.SortMethod, ascending: Bool) {
        Task {
            await viewModel.setSort(method: method, ascending: ascending)
            updateDataSource()
            updateMoreMenu()
        }
    }

    func toggleFilter(method: LibraryFilter.FilterMethod, value: String? = nil) {
        Task {
            await viewModel.toggleFilter(method: method, value: value)
            updateDataSource()
            if #available(iOS 26.0, *) {
                updateFilterMenuState()
            } else {
                updateMoreMenu()
            }
        }
    }

    func filterState(for method: LibraryFilter.FilterMethod, value: String? = nil) -> UIMenuElement.State {
        if let filter = viewModel.filters.first(where: { $0.type == method && $0.value == value }) {
            filter.exclude ? .mixed : .on
        } else {
            .off
        }
    }

    func removeFilterAction() -> UIAction {
        UIAction(
            title: NSLocalizedString("REMOVE_FILTER"),
            image: UIImage(systemName: "minus.circle")
        ) { [weak self] _ in
            Task {
                self?.viewModel.filters = []
                await self?.viewModel.loadLibrary()
                self?.updateDataSource()
                self?.updateMoreMenu()
            }
        }
    }

    func filtersSubtitle() -> String? {
        guard !viewModel.filters.isEmpty else { return nil }
        var options: [String] = []
        var methods: Set<LibraryFilter.FilterMethod> = []
        for filterMethod in LibraryFilter.FilterMethod.allCases {
            // ensure we only list each method type once (e.g. for multiple source filters)
            guard methods.insert(filterMethod).inserted else {
                continue
            }
            if let filter = viewModel.filters.first(where: { $0.type == filterMethod }) {
                guard options.count < 3 else {
                    options.removeLast() // make subtitle fit in two lines
                    options.append(NSLocalizedString("AND_MORE"))
                    break
                }
                if filter.exclude {
                    options.append(String(format: NSLocalizedString("NOT_%@"), filterMethod.title))
                } else {
                    options.append(filterMethod.title)
                }
            }
        }
        return options.joined(separator: NSLocalizedString("FILTER_SEPARATOR"))
    }

    @available(iOS 26.0, *)
    func updateFilterMenuState() {
        // _contextMenuInteraction only exists on ios 26+
        // a similar thing could probably be achieved on lower versions by putting a UIButton in the bar button custom view
        let contextMenuInteraction = moreBarButton.value(forKey: "_contextMenuInteraction") as? UIContextMenuInteraction
        guard let contextMenuInteraction else { return }

        func updateFilterSubmenu(_ menu: UIMenu) -> UIMenu {
            menu.subtitle = self.filtersSubtitle()
            return menu.replacingChildren(menu.children.map { element in
                guard let action = element as? UIAction else { return element }
                if let method = LibraryFilter.FilterMethod.allCases.first(where: { $0.title == action.title }) {
                    action.state = filterState(for: method)
                }
                return action
            })
        }

        contextMenuInteraction.updateVisibleMenu { menu in
            if menu.title == NSLocalizedString("BUTTON_FILTER") {
                updateFilterSubmenu(menu)
            } else if menu.title == LibraryFilter.FilterMethod.source.title {
                menu.replacingChildren(self.viewModel.sourceKeys.map { key in
                    UIAction(
                        title: SourceManager.shared.store.source(for: key)?.name ?? key,
                        attributes: .keepsMenuPresented,
                        state: self.filterState(for: .source, value: key)
                    ) { [weak self] _ in
                        self?.toggleFilter(method: .source, value: key)
                    }
                })
            } else if menu.title == LibraryFilter.FilterMethod.contentRating.title {
                menu.replacingChildren(MangaContentRating.allCases.map { rating in
                    UIAction(
                        title: rating.title,
                        attributes: .keepsMenuPresented,
                        state: self.filterState(for: .contentRating, value: rating.stringValue)
                    ) { [weak self] _ in
                        self?.toggleFilter(method: .contentRating, value: rating.stringValue)
                    }
                })
            } else if menu.title == LibraryFilter.FilterMethod.category.title {
                menu.replacingChildren(self.viewModel.categories.map { category in
                    UIAction(
                        title: category,
                        attributes: .keepsMenuPresented,
                        state: self.filterState(for: .category, value: category)
                    ) { [weak self] _ in
                        self?.toggleFilter(method: .category, value: category)
                    }
                })
            } else {
                menu.replacingChildren(menu.children.map { element in
                    guard let menu = element as? UIMenu else { return element }
                    if menu.children.first?.title == NSLocalizedString("SORT_BY") {
                        let shouldShowRemoveFilter = !self.viewModel.filters.isEmpty
                        let isShowingRemoveFilter = menu.children.last?.title == NSLocalizedString("REMOVE_FILTER")

                        let updatedChildren = menu.children.map { element in
                            if element.title == NSLocalizedString("BUTTON_FILTER"), let menu = element as? UIMenu {
                                updateFilterSubmenu(menu) as UIMenuElement
                            } else {
                                element
                            }
                        }

                        if shouldShowRemoveFilter && !isShowingRemoveFilter {
                            return menu.replacingChildren(updatedChildren + [removeFilterAction()])
                        } else if !shouldShowRemoveFilter && isShowingRemoveFilter {
                            return menu.replacingChildren(updatedChildren.dropLast())
                        }
                    }
                    return element
                })
            }
        }

        if !viewModel.filters.isEmpty {
            moreBarButton.isSelected = true
            moreBarButton.image = UIImage(systemName: "line.3.horizontal.decrease")?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
        } else {
            moreBarButton.isSelected = false
            moreBarButton.image = UIImage(systemName: "ellipsis")
        }
    }

    func updateMoreMenu() {
        let selectAction = UIAction(
            title: NSLocalizedString("SELECT"),
            image: UIImage(systemName: "checkmark.circle")
        ) { [weak self] _ in
            guard let self else { return }
            self.setEditing(true, animated: true)
        }

        let layoutActions = [
            UIAction(
                title: NSLocalizedString("LAYOUT_GRID"),
                image: UIImage(systemName: "square.grid.2x2"),
                state: usesListLayout ? .off : .on
            ) { [weak self] _ in
                guard let self, self.usesListLayout else { return }
                self.usesListLayout = false
                self.collectionView.setCollectionViewLayout(self.makeCollectionViewLayout(), animated: true)
                self.collectionView.reloadData()
                self.updateMoreMenu()
            },
            UIAction(
                title: NSLocalizedString("LAYOUT_LIST"),
                image: UIImage(systemName: "list.bullet"),
                state: usesListLayout ? .on : .off
            ) { [weak self] _ in
                guard let self, !self.usesListLayout else { return }
                self.usesListLayout = true
                self.collectionView.setCollectionViewLayout(self.makeCollectionViewLayout(), animated: true)
                self.collectionView.reloadData()
                self.updateMoreMenu()
            }
        ]

        let sortMenu = UIMenu(
            title: NSLocalizedString("SORT_BY"),
            subtitle: viewModel.sortMethod.title,
            image: UIImage(systemName: "arrow.up.arrow.down"),
            children: [
                UIMenu(options: .displayInline, children: LibraryViewModel.SortMethod.allCases.map { method in
                    UIAction(
                        title: method.title,
                        state: viewModel.sortMethod == method ? .on : .off
                    ) { [weak self] _ in
                        self?.setSort(method: method, ascending: false)
                    }
                }),
                UIMenu(options: .displayInline, children: [false, true].map { ascending in
                    UIAction(
                        title: ascending ? viewModel.sortMethod.ascendingTitle : viewModel.sortMethod.descendingTitle,
                        state: viewModel.sortAscending == ascending ? .on : .off
                    ) { [weak self] _ in
                        guard let self else { return }
                        self.setSort(method: self.viewModel.sortMethod, ascending: ascending)
                    }
                })
            ]
        )

        let filterMenu = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else {
                completion([])
                return
            }
            let attributes: UIMenuElement.Attributes = if #available(iOS 16.0, *) {
                .keepsMenuPresented
            } else {
                []
            }
            let filters = UIMenu(
                title: NSLocalizedString("BUTTON_FILTER"),
                subtitle: self.filtersSubtitle(),
                image: UIImage(systemName: "line.3.horizontal.decrease"),
                children: LibraryFilter.FilterMethod.allCases.compactMap { method in
                    guard method.isAvailable else { return nil }
                    return UIAction(
                        title: method.title,
                        image: method.image,
                        attributes: attributes,
                        state: self.filterState(for: method)
                    ) { [weak self] _ in
                        self?.toggleFilter(method: method)
                    }
                } + [
                    UIMenu(
                        title: LibraryFilter.FilterMethod.contentRating.title,
                        image: LibraryFilter.FilterMethod.contentRating.image,
                        children: MangaContentRating.allCases.map { rating in
                            UIAction(
                                title: rating.title,
                                attributes: attributes,
                                state: self.filterState(for: .contentRating, value: rating.stringValue)
                            ) { [weak self] _ in
                                self?.toggleFilter(method: .contentRating, value: rating.stringValue)
                            }
                        }
                    ),
                    UIMenu(
                        title: LibraryFilter.FilterMethod.source.title,
                        image: LibraryFilter.FilterMethod.source.image,
                        children: self.viewModel.sourceKeys.map { key in
                            UIAction(
                                title: SourceManager.shared.store.source(for: key)?.name ?? key,
                                attributes: attributes,
                                state: self.filterState(for: .source, value: key)
                            ) { [weak self] _ in
                                self?.toggleFilter(method: .source, value: key)
                            }
                        }
                    ),
                    UIMenu(
                        title: LibraryFilter.FilterMethod.category.title,
                        image: LibraryFilter.FilterMethod.category.image,
                        children: self.viewModel.categories.map { category in
                            UIAction(
                                title: category,
                                attributes: attributes,
                                state: self.filterState(for: .category, value: category)
                            ) { [weak self] _ in
                                self?.toggleFilter(method: .category, value: category)
                            }
                        }
                    )
                ]
            )
            if self.viewModel.filters.isEmpty {
                completion([filters])
            } else {
                completion([filters, self.removeFilterAction()])
            }
        }

        moreBarButton.menu = UIMenu(
            children: [
                UIMenu(options: .displayInline, children: [selectAction]),
                UIMenu(options: .displayInline, children: layoutActions),
                UIMenu(options: .displayInline, children: [sortMenu, filterMenu])
            ]
        )

        if #available(iOS 26.0, *) {
            if !viewModel.filters.isEmpty {
                moreBarButton.isSelected = true
                moreBarButton.image = UIImage(systemName: "line.3.horizontal.decrease")?
                    .withTintColor(.white, renderingMode: .alwaysOriginal)
            } else {
                moreBarButton.isSelected = false
                moreBarButton.image = UIImage(systemName: "ellipsis")
            }
        }
    }
}

// MARK: - Listing Header Delegate
extension LibraryViewController: LibraryCategorySelectionHeaderDelegate {
    nonisolated func optionSelected(_ indexPath: IndexPath) {
        Task { @MainActor in
            guard !ignoreOptionChange else {
                ignoreOptionChange = false
                return
            }
            if indexPath.section == 0 {
                if indexPath.row == 0 {
                    viewModel.currentCategory = nil
                } else {
                    viewModel.currentCategory = ""
                }
            } else if indexPath.section == 1 && !viewModel.categories.isEmpty {
                viewModel.currentCategory = viewModel.categories[indexPath.row]
            } else if indexPath.section == 2 || (indexPath.section == 1 && viewModel.categories.isEmpty) {
                viewModel.currentCategory = viewModel.filterGroups[indexPath.row].title
            }
            locked = viewModel.isCategoryLocked()
            updateLockState()
            deselectAllItems()
            updateToolbar()
            updateNavbarItems()

            await viewModel.loadLibrary()
            updateEmptyStack()
            updateDataSource()
        }
    }
}

// MARK: - Collection View Delegate
extension LibraryViewController {
    // support two finger drag to select
    func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool {
        true
    }

    func collectionView(_ collectionView: UICollectionView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath) {
        setEditing(true, animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let info = dataSource.itemIdentifier(for: indexPath) else { return }

        if isEditing {
            let cell = collectionView.cellForItem(at: indexPath)
            guard let cell else { return }
            if let cell = cell as? MangaGridCell {
                cell.setSelected(true)
            } else if let cell = cell as? MangaListCell {
                cell.setSelected(true)
            }
            if #available(iOS 17.5, *) {
                UISelectionFeedbackGenerator().selectionChanged(at: cell.center)
            } else {
                UISelectionFeedbackGenerator().selectionChanged()
            }
            updateNavbarItems()
            updateToolbar()
            return
        }

        if AppSettings.library.opensReaderView.get() {
            Task {
                // get next chapter to read
                let (sortedChapters, nextChapter) = await MangaManager.shared.getNextChapter(mangaId: info.id)

                if let chapter = nextChapter {
                    // open reader view
                    guard let source = await SourceManager.shared.source(for: info.id.sourceKey) else {
                        return
                    }
                    let manga = AidokuRunner.Manga(
                        sourceKey: info.id.sourceKey,
                        key: info.id.mangaKey,
                        title: info.title ?? "",
                        chapters: sortedChapters
                    )
                    let readerController = ReaderViewController(
                        source: source,
                        manga: manga,
                        chapter: chapter
                    )
                    let navigationController = ReaderNavigationController(
                        readerViewController: readerController,
                        mangaInfo: info
                    )
                    if #available(iOS 18.0, *) {
                        navigationController.preferredTransition = .zoom { context in
                            guard
                                let navigationController = context.zoomedViewController as? ReaderNavigationController,
                                let info = navigationController.mangaInfo,
                                let indexPath = self.dataSource.indexPath(for: info),
                                let cell = self.collectionView.cellForItem(at: indexPath)
                            else {
                                return nil
                            }
                            if let cell = cell as? MangaListCell {
                                return cell.coverImageView
                            } else {
                                return cell.contentView
                            }
                        }
                    }
                    navigationController.modalPresentationStyle = .fullScreen
                    present(navigationController, animated: true)
                } else {
                    // no chapter to read, open manga page
                    let indexPath = dataSource.indexPath(for: info) ?? indexPath // get new index path in case it changed
                    super.collectionView(collectionView, didSelectItemAt: indexPath)
                }
            }
        } else {
            super.collectionView(collectionView, didSelectItemAt: indexPath)
        }

        if !AppSettings.general.incognitoMode.get() {
            Task {
                await CoreDataManager.shared.setOpened(mangaId: info.id)
                await self.viewModel.mangaOpened(mangaId: info.id)
                self.updateDataSource()
            }
        }

        collectionView.deselectItem(at: indexPath, animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        if isEditing {
            let cell = collectionView.cellForItem(at: indexPath)
            if let cell = cell as? MangaGridCell {
                cell.setSelected(false)
            } else if let cell = cell as? MangaListCell {
                cell.setSelected(false)
            }
            updateNavbarItems()
            updateToolbar()
        }
    }

    // don't highlighting when selecting during editing
    override func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard !isEditing else { return }
        super.collectionView(collectionView, didHighlightItemAt: indexPath)
    }

    private func mangaInfo(at path: IndexPath) -> MangaInfo {
        let manga: [MangaInfo] = if path.section == 0 && !viewModel.pinnedManga.isEmpty {
            viewModel.pinnedManga
        } else {
            viewModel.manga
        }

        return manga[path.row]
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first else { return nil }

        let manga = mangaInfo(at: indexPath)
        let mangaInfo = indexPaths.map(mangaInfo(at:))

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ -> UIMenu? in
            var actions: [UIMenuElement] = []
            let singleAttributes = mangaInfo.count > 1
                ? .disabled
                : UIMenuElement.Attributes()

            if let url = manga.url {
                actions.append(UIMenu(identifier: .share, options: .displayInline, children: [
                    UIAction(
                        title: NSLocalizedString("SHARE"),
                        image: UIImage(systemName: "square.and.arrow.up"),
                        attributes: singleAttributes
                    ) { _ in
                        let activityViewController = UIActivityViewController(
                            activityItems: [url],
                            applicationActivities: nil
                        )
                        activityViewController.popoverPresentationController?.sourceView = self.view
                        activityViewController.popoverPresentationController?.sourceRect = collectionView.cellForItem(at: indexPath)?.frame ?? .zero

                        self.present(activityViewController, animated: true)
                    }
                ]))
            }

            if AppSettings.library.opensReaderView.get(), mangaInfo.count == 1 {
                actions.append(UIAction(
                    title: NSLocalizedString("MANGA_INFO"),
                    image: UIImage(systemName: "info.circle"),
                    attributes: singleAttributes
                ) { _ in
                    self.openInfoView(info: mangaInfo[0], zoom: false)
                })
            }

            if !self.viewModel.categories.isEmpty {
                actions.append(UIAction(
                    title: NSLocalizedString("EDIT_CATEGORIES"),
                    image: UIImage(systemName: "folder.badge.gearshape"),
                    attributes: singleAttributes
                ) { _ in
                    let manga = manga.toManga()
                    self.present(
                        UINavigationController(
                            rootViewController: CategorySelectViewController(
                                manga: manga.toNew()
                            )
                        ),
                        animated: true
                    )
                })
            }

            actions.append(UIAction(
                title: NSLocalizedString("MIGRATE"),
                image: UIImage(systemName: "arrow.left.arrow.right")
            ) { _ in
                let manga = mangaInfo.map { $0.toManga().toNew() }
                let migrateView = MigrateSelectDestinationView(
                    selectedSeries: manga,
                    selectedSources: manga.count == 1
                        ? SourceManager.shared.store.source(for: manga[0].sourceKey).flatMap { [$0.toInfo()] } ?? []
                        : []
                )
                let viewController = SwiftUINavigationViewController(rootView: migrateView)
                self.present(viewController, animated: true)
            })

            var bottomMenuChildren: [UIMenuElement] = []

            bottomMenuChildren.append(UIMenu(title: NSLocalizedString("MARK_ALL"), image: nil, children: [
                // read chapters
                UIAction(title: NSLocalizedString("READ"), image: UIImage(systemName: "checkmark.circle")) { _ in
                    UIApplication.shared.appDelegate?.showLoadingIndicator()

                    Task {
                        for manga in mangaInfo {
                            let manga = manga.toManga()
                            let chapters = await CoreDataManager.shared.getChapters(mangaId: manga.identifier)

                            await HistoryManager.shared.addHistory(
                                mangaId: manga.identifier,
                                chapters: chapters.map { $0.toNew() }
                            )
                        }

                        await UIApplication.shared.appDelegate?.hideLoadingIndicator()
                    }
                },
                // unread chapters
                UIAction(title: NSLocalizedString("UNREAD"), image: UIImage(systemName: "minus.circle")) { _ in
                    UIApplication.shared.appDelegate?.showLoadingIndicator()

                    Task {
                        for manga in mangaInfo {
                            let chapters = await CoreDataManager.shared.getChapters(mangaId: manga.id)
                            await HistoryManager.shared.removeHistory(
                                chapterIds: chapters.map { $0.identifier }
                            )
                        }

                        await UIApplication.shared.appDelegate?.hideLoadingIndicator()
                    }
                }
            ]))

            let downloadAllAction = UIAction(title: NSLocalizedString("ALL")) { _ in
                let downloadOnlyOnWifi = AppSettings.downloads.downloadOnlyOnWifi.get()
                if downloadOnlyOnWifi && Reachability.getConnectionType() == .wifi || !downloadOnlyOnWifi  {
                    Task {
                        for mangaInfo in mangaInfo {
                            await DownloadManager.shared.downloadAll(manga: mangaInfo.toManga().toNew())
                        }
                    }
                } else {
                    self.presentAlert(
                        title: NSLocalizedString("NO_WIFI_ALERT_TITLE"),
                        message: NSLocalizedString("NO_WIFI_ALERT_MESSAGE")
                    )
                }
            }

            func downloadUnreadAction(limit: Int? = nil) -> UIAction {
                let title = if limit == 1 {
                    NSLocalizedString("NEXT_UNREAD")
                } else {
                    limit.map {
                        String(format: NSLocalizedString("NEXT_%i_UNREAD"), $0)
                    } ?? NSLocalizedString("UNREAD")
                }

                return UIAction(title: title) { _ in
                    let downloadOnlyOnWifi = AppSettings.downloads.downloadOnlyOnWifi.get()
                    if downloadOnlyOnWifi && Reachability.getConnectionType() == .wifi || !downloadOnlyOnWifi {
                        Task {
                            for manga in mangaInfo {
                                await DownloadManager.shared.downloadUnread(manga: manga.toManga().toNew(), limit: limit)
                            }
                        }
                    } else {
                        self.presentAlert(
                            title: NSLocalizedString("NO_WIFI_ALERT_TITLE"),
                            message: NSLocalizedString("NO_WIFI_ALERT_MESSAGE")
                        )
                    }
                }
            }

            if
                manga.id.sourceKey != LocalSourceRunner.sourceKey,
                SourceManager.shared.store.isInstalled(sourceKey: manga.id.sourceKey)
            {
                bottomMenuChildren.append(UIMenu(
                    title: NSLocalizedString("DOWNLOAD"),
                    image: UIImage(systemName: "arrow.down.circle"),
                    children: [
                        downloadUnreadAction(limit: 1),
                        downloadUnreadAction(limit: 5),
                        downloadUnreadAction(limit: 10),
                        downloadUnreadAction(),
                        downloadAllAction
                    ]
                ))
            }

            if self.viewModel.isInRealCategory {
                bottomMenuChildren.append(UIAction(
                    title: NSLocalizedString("REMOVE_FROM_CATEGORY"),
                    image: UIImage(systemName: "folder.badge.minus"),
                    attributes: .destructive
                ) { _ in
                    self.removeFromCategory(mangaInfo: mangaInfo)
                })
            }

            bottomMenuChildren.append(UIAction(
                title: NSLocalizedString("REMOVE_FROM_LIBRARY"),
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { _ in
                self.removeFromLibrary(mangaInfo: mangaInfo)
            })

            actions.append(UIMenu(options: .displayInline, children: bottomMenuChildren))

            return UIMenu(title: "", children: actions)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        self.collectionView(collectionView, contextMenuConfigurationForItemsAt: [indexPath], point: point)
    }
}

// MARK: - Search Results
extension LibraryViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        guard searchController.searchBar.text != lastSearch else { return }
        lastSearch = searchController.searchBar.text
        Task {
            await viewModel.search(query: searchController.searchBar.text ?? "")
            updateDataSource()
        }
    }
}

// MARK: - Undoable Methods
extension LibraryViewController {
    struct LibraryRemovalSnapshot {
        let manga: Manga
        let chapters: [Chapter]
        let trackItems: [TrackItem]
        let categories: [String]
    }

    @discardableResult
    func removeFromLibrary(mangaInfo: [MangaInfo]) -> Task<Void, Never>? {
        let mangaCount = mangaInfo.count
        let actionName =
            mangaCount > 1
            ? String(
                format: NSLocalizedString("REMOVING_%i_ITEMS_FROM_LIBRARY"), mangaCount
            ) : NSLocalizedString("REMOVING_(ONE)_ITEM_FROM_LIBRARY")

        let ids = mangaInfo.map(\.id)

        return Task { [weak self] in
            guard let self else { return }

            let removedManga: [LibraryRemovalSnapshot] = await CoreDataManager.shared.container.performBackgroundTask { context in
                ids.compactMap {
                    guard let manga = CoreDataManager.shared.getManga(mangaId: $0, context: context)?.toManga() else {
                        return nil
                    }
                    let chapters = CoreDataManager.shared.getChapters(mangaId: $0, context: context).map { $0.toChapter() }
                    let trackItems = CoreDataManager.shared.getTracks(mangaId: $0, context: context).map { $0.toItem() }
                    let categories = CoreDataManager.shared.getCategories(mangaId: $0, context: context).compactMap { $0.title }
                    return LibraryRemovalSnapshot(
                        manga: manga,
                        chapters: chapters,
                        trackItems: trackItems,
                        categories: categories
                    )
                }
            }

            guard !Task.isCancelled else { return }

            self.undoManager.setActionName(actionName)
            self.undoManager.registerUndo(withTarget: self) { target in
                target.undoManager.registerUndo(withTarget: target) { redoTarget in
                    redoTarget.removeFromLibrary(mangaInfo: mangaInfo)
                }

                Task {
                    for snapshot in removedManga {
                        await MangaManager.shared.restoreToLibrary(
                            manga: snapshot.manga,
                            chapters: snapshot.chapters,
                            trackItems: snapshot.trackItems,
                            categories: snapshot.categories
                        )
                    }

                    NotificationCenter.default.post(name: .updateLibrary, object: nil)
                }
            }

            await self.viewModel.removeFromLibrary(mangaIds: mangaInfo.map { $0.id })
            self.updateDataSource()
        }
    }

    @discardableResult
    func removeFromCategory(mangaInfo: [MangaInfo]) -> Task<Void, Never>? {
        guard let currentCategory = viewModel.currentCategory else { return nil }
        let mangaCount = mangaInfo.count
        let actionName =
            mangaCount > 1
            ? String(
                format: NSLocalizedString("REMOVING_%i_ITEMS_FROM_CATEGORY_%@"),
                mangaCount, currentCategory)
            : String(
                format: NSLocalizedString("REMOVING_(ONE)_ITEM_FROM_CATEGORY_%@"),
                currentCategory)
        undoManager.setActionName(actionName)

        undoManager.registerUndo(withTarget: self) { target in
            target.undoManager.registerUndo(withTarget: target) { redoTarget in
                redoTarget.removeFromCategory(mangaInfo: mangaInfo)
            }

            Task {
                for manga in mangaInfo {
                    await target.viewModel.addToCurrentCategory(manga: manga)
                }

                NotificationCenter.default.post(name: .updateMangaCategories, object: nil)
            }
        }

        return Task { [weak self] in
            guard let self else { return }

            for manga in mangaInfo {
                await self.viewModel.removeFromCurrentCategory(manga: manga)
            }

            self.updateDataSource()
        }
    }
}
