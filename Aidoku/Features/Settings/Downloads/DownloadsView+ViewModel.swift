//
//  DownloadsView+ViewModel.swift
//  Aidoku
//
//  Created by Skitty on 7/21/25.
//

import SwiftUI
import Combine

extension DownloadsView {
    @MainActor
    class ViewModel: ObservableObject {
        @Published var downloadedManga: [DownloadedMangaInfo] = []
        @Published var isLoading = true
        @Published var totalSize: String = ""
        @Published var totalCount = 0
        @Published var showingDeleteAllConfirmation = false
        @Published var showingMigrateNotice = false

        // Non-reactive state for background updates
        private var backgroundUpdateInProgress = false
        private var backgroundUpdatePending = false
        private var activeDeletionCount = 0
        private var lastUpdateId = UUID()
        private var updateDebouncer: Timer?
        private var cancellables = Set<AnyCancellable>()

        init() {
            setupNotificationObservers()
        }
    }
}

extension DownloadsView.ViewModel {
    // Group manga by source for sectioned display
    var groupedManga: [(source: String, manga: [DownloadedMangaInfo])] {
        let grouped = Dictionary(grouping: downloadedManga) { $0.sourceId }
        return grouped
            .sorted { $0.key < $1.key }
            .map { (source: getSourceDisplayName($0.key), manga: $0.value) }
    }

    func loadDownloadedManga() async {
        withAnimation(.easeInOut(duration: 0.2)) {
            isLoading = true
        }

        let manga = await DownloadManager.shared.getAllDownloadedManga()
        let formattedSize = await DownloadManager.shared.getFormattedTotalDownloadedSize()
        let shouldMigrate = await DownloadManager.shared.checkForOldMetadata()

        withAnimation(.easeInOut(duration: 0.3)) {
            downloadedManga = manga
            totalSize = formattedSize
            totalCount = manga.count
            isLoading = false
            showingMigrateNotice = shouldMigrate
        }
    }

    /// Background update that preserves user navigation and minimizes UI disruption
    private func performBackgroundUpdate() async {
        // Prevent concurrent background updates, but run once more after the current mutation settles
        guard activeDeletionCount == 0 else {
            backgroundUpdatePending = true
            return
        }
        guard !backgroundUpdateInProgress else {
            backgroundUpdatePending = true
            return
        }
        backgroundUpdateInProgress = true
        backgroundUpdatePending = false
        defer {
            backgroundUpdateInProgress = false
            if backgroundUpdatePending && activeDeletionCount == 0 {
                backgroundUpdatePending = false
                Task { [weak self] in
                    await self?.performBackgroundUpdate()
                }
            }
        }

        let updateId = UUID()
        lastUpdateId = updateId

        // Fetch new data in background
        let newManga = await DownloadManager.shared.getAllDownloadedManga()
        let newFormattedSize = await DownloadManager.shared.getFormattedTotalDownloadedSize()

        await MainActor.run {
            // Check if this update is still relevant (not superseded by another)
            guard updateId == lastUpdateId, activeDeletionCount == 0 else { return }

            // Perform selective updates using intelligent diffing
            updateDataSelectively(
                newManga: newManga,
                newTotalSize: newFormattedSize
            )
        }
    }

    /// Intelligently update only changed data to preserve navigation state
    private func updateDataSelectively(newManga: [DownloadedMangaInfo], newTotalSize: String) {
        let oldManga = downloadedManga

        // Update totals immediately as they don't affect navigation
        totalSize = newTotalSize
        totalCount = newManga.count

        // Only update manga list if there are actual changes
        if !areMangaListsEqual(oldManga, newManga) {
            // Use smooth animation for data changes
            withAnimation(.easeInOut(duration: 0.3)) {
                downloadedManga = newManga
            }
        }
    }

    /// Compare manga lists efficiently to avoid unnecessary updates
    private func areMangaListsEqual(_ lhs: [DownloadedMangaInfo], _ rhs: [DownloadedMangaInfo]) -> Bool {
        guard lhs.count == rhs.count else { return false }

        // Quick comparison by ID and key properties
        for (old, new) in zip(lhs, rhs) {
            if old.id != new.id ||
               old.totalSize != new.totalSize ||
               old.chapterCount != new.chapterCount ||
               old.isInLibrary != new.isInLibrary {
                return false
            }
        }
        return true
    }

    /// Debounced update to prevent excessive refreshes
    private func scheduleBackgroundUpdate() {
        updateDebouncer?.invalidate()
        updateDebouncer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            Task {
                await self?.performBackgroundUpdate()
            }
        }
    }

    private func setupNotificationObservers() {
        // High-priority updates that need immediate response
        let immediateUpdateNotifications: [Notification.Name] = [
            .downloadRemoved,
            .downloadsRemoved
        ]

        for notification in immediateUpdateNotifications {
            NotificationCenter.default.publisher(for: notification)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        await self?.performBackgroundUpdate()
                    }
                }
                .store(in: &cancellables)
        }

        // Low-priority updates that can be debounced
        let debouncedUpdateNotifications: [Notification.Name] = [
            .downloadFinished,
            .downloadFailed,
            .downloadsCancelled,
            .downloadsQueued,
            .downloadsPaused,
            .downloadsResumed,
            .addToLibrary,
            .removeFromLibrary,
            .updateLibrary,
            .updateHistory
        ]

        for notification in debouncedUpdateNotifications {
            NotificationCenter.default.publisher(for: notification)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        self?.scheduleBackgroundUpdate()
                    }
                }
                .store(in: &cancellables)
        }
    }

    private func getSourceDisplayName(_ sourceKey: String) -> String {
        if let source = SourceManager.shared.store.source(for: sourceKey) {
            source.name
        } else {
            sourceKey
        }
    }

    func deleteAllChapters() {
        // clear manga in ui
        withAnimation(.easeOut(duration: 0.3)) {
            downloadedManga = []
        }

        Task {
            await DownloadManager.shared.deleteAll()
        }
    }

    func delete(manga: DownloadedMangaInfo) {
        if let index = downloadedManga.firstIndex(of: manga) {
            downloadedManga.remove(at: index)
        }

        Task {
            await DownloadManager.shared.deleteChapters(for: manga.mangaIdentifier)
        }
    }

    func delete(mangaIds: Set<MangaIdentifier>) {
        let selected = downloadedManga.filter { mangaIds.contains($0.mangaIdentifier) }
        activeDeletionCount += 1
        lastUpdateId = UUID()
        withAnimation(.easeOut(duration: 0.3)) {
            downloadedManga.removeAll { mangaIds.contains($0.mangaIdentifier) }
            totalCount = downloadedManga.count
            let remainingSize = downloadedManga.reduce(Int64(0)) { $0 + $1.totalSize }
            totalSize = ByteCountFormatter.string(fromByteCount: remainingSize, countStyle: .file)
        }

        Task {
            for manga in selected {
                await DownloadManager.shared.deleteChapters(for: manga.mangaIdentifier)
            }
            activeDeletionCount -= 1
            await performBackgroundUpdate()
        }
    }

    func confirmDeleteAll() {
        showingDeleteAllConfirmation = true
    }

    func migrate() {
        UIApplication.shared.appDelegate?.showLoadingIndicator()
        Task {
            await DownloadManager.shared.migrateOldMetadata()
            await loadDownloadedManga()
            await UIApplication.shared.appDelegate?.hideLoadingIndicator()
        }
    }
}
