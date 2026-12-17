//
//  DownloadQueue.swift
//  Aidoku
//
//  Created by Skitty on 5/13/22.
//

import AidokuRunner
@preconcurrency import BackgroundTasks
import Foundation

// stores queued and active downloads
// creates a downloadtask for every source
// only one chapter per source is downloaded at a time
actor DownloadQueue {
    private let cache: DownloadCache
    private var onCompletion: (() -> Void)?

    private(set) var queue: [String: [Download]] = [:] // all queued downloads stored under source id
    private var tasks: [String: DownloadTask] = [:] // tasks for each source
    private var progressBlocks: [ChapterIdentifier: (Int, Int) -> Void] = [:]

    private enum BackgroundWaitResult {
        case completed
        case expired
    }

    private struct BackgroundRun {
        let id: UUID
        let task: ProgressReporting
        let complete: @Sendable (Bool) -> Void
        var expired = false
    }

    private var paused = false
    private var registeredTask = false
    private var totalDownloads: Int = 0
    private var completedDownloads: Int = 0
    private var bgRun: BackgroundRun?
    private var bgTask: ProgressReporting? { bgRun?.task }
    private var bgCompletionContinuation: CheckedContinuation<BackgroundWaitResult, Never>?
    private var pendingExpiredBgRunIds: Set<UUID> = []
    private var completedBgRunIds: [UUID] = []
    private var sendCancelNotification = true

    private static let taskIdentifier = (Bundle.main.bundleIdentifier ?? "") + ".download"

    init(cache: DownloadCache, onCompletion: (() -> Void)? = nil) {
        self.cache = cache
        self.onCompletion = onCompletion
    }

    func setOnCompletion(_ onCompletion: (() -> Void)?) {
        self.onCompletion = onCompletion
    }

    func start() async {
        paused = false

        guard !queue.isEmpty else { return }

#if !targetEnvironment(simulator)
        if
            bgTask == nil,
            #available(iOS 26.0, *),
            AppSettings.downloads.background.get(),
            !ProcessInfo.processInfo.isMacCatalystApp
        {
            await register()

            let request = BGContinuedProcessingTaskRequest(
                identifier: Self.taskIdentifier,
                title: NSLocalizedString("DOWNLOADING"),
                subtitle: NSLocalizedString("PROCESSING_QUEUE")
            )
            do {
                try await BGTaskScheduler.shared.submit(request: request)
                return
            } catch {
                LogManager.logger.error("Failed to start background downloading: \(error)")
            }
        }
#endif

        await initAndResumeTasks()
    }

    private func initAndResumeTasks() async {
        for (sourceKey, downloads) in queue {
            guard !paused, bgRun?.expired != true else { return }
            if tasks[sourceKey] == nil {
                let task = DownloadTask(id: sourceKey, cache: cache, downloads: downloads)
                await task.setDelegate(delegate: self)
                guard !paused, bgRun?.expired != true else { return }
                guard queue[sourceKey] != nil else { continue }
                if tasks[sourceKey] == nil {
                    tasks[sourceKey] = task
                }
            }
            await tasks[sourceKey]?.resume()
        }
    }

    func resume() async {
        if let bgRun {
            guard !bgRun.expired else { return }
            paused = false
            await initAndResumeTasks()
            return
        }

        paused = false

        if #available(iOS 26.0, *), AppSettings.downloads.background.get() {
            await start()
            guard !paused else { return }
            await withTaskGroup(of: Void.self) { group in
                for task in tasks.values {
                    group.addTask { await task.resume() }
                }
            }
            return
        }

        await initAndResumeTasks()
    }

    func pause() async {
        paused = true

        if #available(iOS 26.0, *) {
            if let task = bgTask as? BGContinuedProcessingTask {
                task.updateTitle(
                    NSLocalizedString("DOWNLOADING"),
                    subtitle: NSLocalizedString("PAUSED")
                )
            }
        }

        await withTaskGroup(of: Void.self) { group in
            for task in tasks.values {
                group.addTask { await task.pause() }
            }
        }
    }

    @discardableResult
    func add(chapters: [AidokuRunner.Chapter], manga: AidokuRunner.Manga, autoStart: Bool = true) async -> [Download] {
        var downloads: [Download] = []
        for chapter in chapters {
            let identifier = ChapterIdentifier(
                sourceKey: manga.sourceKey,
                mangaKey: manga.key,
                chapterKey: chapter.key
            )
            guard !(await cache.isChapterDownloaded(identifier: identifier)) else {
                continue
            }

            // create tmp directory so we know it's queued
            let tmpDirectory = cache.tmpDirectory(for: identifier)
            tmpDirectory.removeItem() // remove in case it exists from a previous failed download
            tmpDirectory.createDirectory()

            let download = Download.from(manga: manga, chapter: chapter)
            downloads.append(download)
            if queue[manga.sourceKey] == nil {
                queue[manga.sourceKey] = [download]
            } else {
                queue[manga.sourceKey]?.append(download)
                await tasks[manga.sourceKey]?.add(download: download)
            }
        }
        totalDownloads += downloads.count
        bgTask?.progress.totalUnitCount = Int64(totalDownloads)
        if autoStart {
            await start()
        }
        saveQueueState()
        return downloads
    }

    func cancelDownload(for chapter: ChapterIdentifier) async {
        if let task = tasks[chapter.sourceKey] {
            await task.cancel(chapter: chapter)
        } else {
            // no longer in queue but the tmp download directory still exists, so we should remove it
            cache.tmpDirectory(for: chapter).removeItem()
        }
        saveQueueState()
    }

    func cancelDownloads(for chapters: [ChapterIdentifier]) async {
        // disable individual download cancelled notifications
        sendCancelNotification = false
        defer { sendCancelNotification = true }
        for chapter in chapters {
            if let task = tasks[chapter.sourceKey] {
                await task.cancel(chapter: chapter)
            } else {
                cache.tmpDirectory(for: chapter).removeItem()
            }
            if let queueItem = queue[chapter.sourceKey]?.firstIndex(where: {
                $0.chapterIdentifier == chapter
            }) {
                queue[chapter.sourceKey]?.remove(at: queueItem)
                if queue[chapter.sourceKey]?.isEmpty == true {
                    queue.removeValue(forKey: chapter.sourceKey)
                }
            }
        }
        resumeBackgroundWaiter()
        NotificationCenter.default.post(name: .downloadsCancelled, object: chapters)
        saveQueueState()
    }

    func cancelDownloads(for manga: MangaIdentifier) async {
        if let task = tasks[manga.sourceKey] {
            await task.cancel(manga: manga)
        } else {
            cache.directory(for: manga)
                .contentsIncludingHidden
                .filter {
                    $0.lastPathComponent.hasPrefix(DownloadCache.tmpDirectoryPrefix)
                        && !cache.hasFailureMarker(inTmpDirectory: $0)
                }
                .forEach { $0.removeItem() }
        }
        saveQueueState()
    }

    func cancelAll() async {
        sendCancelNotification = false
        defer { sendCancelNotification = true }
        for task in tasks {
            await task.value.cancel()
        }
        queue = [:]
        resumeBackgroundWaiter()
        NotificationCenter.default.post(name: .downloadsCancelled, object: nil)
        saveQueueState()
    }

    // register callback for download progress change
    func onProgress(for chapter: ChapterIdentifier, block: @escaping (Int, Int) -> Void) {
        progressBlocks[chapter] = block
    }

    func removeProgressBlock(for chapter: ChapterIdentifier) {
        progressBlocks.removeValue(forKey: chapter)
    }

    func saveQueueState() {
        let queueData = try? JSONEncoder().encode(queue)
        UserDefaults.standard.set(queueData, forKey: "Data.downloadQueueState")
    }

    func loadQueueState() async {
        guard
            let queueData = UserDefaults.standard.data(forKey: "Data.downloadQueueState"),
            let queueState = try? JSONDecoder().decode([String: [Download]].self, from: queueData)
        else {
            return
        }
        queue = queueState
        if !queue.isEmpty {
            await start()
        }
    }

    func hasQueuedDownloads() -> Bool {
        !queue.isEmpty
    }

    func isRunning() async -> Bool {
        for task in tasks where await task.value.running {
            return true
        }
        return false
    }
}

extension DownloadQueue {
    private func beginBackgroundRun(
        _ task: ProgressReporting,
        id: UUID,
        complete: @escaping @Sendable (Bool) -> Void
    ) -> Bool {
        if pendingExpiredBgRunIds.contains(id) || completedBgRunIds.contains(id) {
            return false
        }
        if let existing = bgRun {
            completeBackgroundRun(id: existing.id, success: false)
        }
        bgRun = BackgroundRun(id: id, task: task, complete: complete)
        totalDownloads = queue.values.reduce(0) { $0 + $1.count }
        completedDownloads = 0
        bgTask?.progress.totalUnitCount = Int64(totalDownloads)
        return true
    }

    private func markBackgroundRunExpired(id: UUID) -> Bool {
        guard !completedBgRunIds.contains(id) else { return false }
        if var run = bgRun, run.id == id {
            guard !run.expired else { return false }
            run.expired = true
            bgRun = run
            paused = true
            if let continuation = bgCompletionContinuation {
                bgCompletionContinuation = nil
                continuation.resume(returning: .expired)
            }
            return true
        }
        // Expiration arrived before beginBackgroundRun(id:) ran on this actor.
        guard pendingExpiredBgRunIds.insert(id).inserted else { return false }
        paused = true
        return true
    }

    private func waitUntilQueueEmpty(runId: UUID) async -> BackgroundWaitResult {
        guard let run = bgRun, run.id == runId, !run.expired else {
            return .expired
        }
        guard !queue.isEmpty else {
            return .completed
        }
        return await withCheckedContinuation { continuation in
            bgCompletionContinuation = continuation
        }
    }

    private func resumeBackgroundWaiter() {
        guard queue.isEmpty else { return }
        guard let continuation = bgCompletionContinuation else { return }
        bgCompletionContinuation = nil
        continuation.resume(returning: .completed)
    }

    private func completeBackgroundRun(
        id: UUID,
        success: Bool,
        fallbackComplete: (@Sendable (Bool) -> Void)? = nil
    ) {
        guard !completedBgRunIds.contains(id) else { return }

        if let run = bgRun, run.id == id {
            if success && run.expired {
                return
            }
            bgRun = nil
            pendingExpiredBgRunIds.remove(id)
            recordCompletedBgRunId(id)
            totalDownloads = queue.values.reduce(0) { $0 + $1.count }
            completedDownloads = 0
            if let continuation = bgCompletionContinuation {
                bgCompletionContinuation = nil
                continuation.resume(returning: success ? .completed : .expired)
            }
            run.complete(success)
            return
        }

        if !success, pendingExpiredBgRunIds.remove(id) != nil {
            recordCompletedBgRunId(id)
            fallbackComplete?(false)
        }
    }

    private func recordCompletedBgRunId(_ id: UUID) {
        completedBgRunIds.append(id)
        if completedBgRunIds.count > 16 {
            completedBgRunIds.removeFirst(completedBgRunIds.count - 16)
        }
    }

#if !targetEnvironment(simulator)
    @available(iOS 26.0, *)
    private func register() async {
        guard !registeredTask else { return }
        registeredTask = true

        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { @Sendable [weak self] task in
            guard let self, let task = task as? BGContinuedProcessingTask else { return }

            let runId = UUID()
            let completeTask: @Sendable (Bool) -> Void = { success in
                task.expirationHandler = nil
                task.setTaskCompleted(success: success)
            }

            task.expirationHandler = {
                Task { @Sendable in
                    guard await self.markBackgroundRunExpired(id: runId) else { return }
                    await DownloadManager.shared.pauseDownloads()
                    await self.completeBackgroundRun(id: runId, success: false, fallbackComplete: completeTask)
                }
            }

            Task { @Sendable in
                guard await self.beginBackgroundRun(task, id: runId, complete: completeTask) else { return }
                await self.initAndResumeTasks()

                // suspend without polling until downloads complete or the task expires
                let result = await self.waitUntilQueueEmpty(runId: runId)
                guard result == .completed else { return }

                await self.completeBackgroundRun(id: runId, success: true)
            }
        }
    }
#endif
}

// MARK: - Task Delegate
extension DownloadQueue: DownloadTaskDelegate {
    func taskCancelled(task: DownloadTask) async {
        await taskFinished(task: task)
    }

    func taskPaused(task _: DownloadTask) async {}

    func taskFinished(task: DownloadTask) async {
        tasks.removeValue(forKey: task.id)
        queue.removeValue(forKey: task.id)
        resumeBackgroundWaiter()
        saveQueueState()
    }

    func downloadFinished(download: Download) async {
        await downloadCancelled(download: download)
        progressBlocks.removeValue(forKey: download.chapterIdentifier)
        onCompletion?()
        NotificationCenter.default.post(name: .downloadFinished, object: download)
    }

    func downloadFailed(download: Download) async {
        await downloadCancelled(download: download)
        progressBlocks.removeValue(forKey: download.chapterIdentifier)
        onCompletion?()
        NotificationCenter.default.post(name: .downloadFailed, object: download)
    }

    func downloadCancelled(download: Download) async {
        var sourceDownloads = queue[download.chapterIdentifier.sourceKey] ?? []
        sourceDownloads.removeAll { $0 == download }
        if sourceDownloads.isEmpty {
            queue.removeValue(forKey: download.chapterIdentifier.sourceKey)
            resumeBackgroundWaiter()
        } else {
            queue[download.chapterIdentifier.sourceKey] = sourceDownloads
        }
        saveQueueState()
        progressBlocks.removeValue(forKey: download.chapterIdentifier)
        if sendCancelNotification {
            NotificationCenter.default.post(name: .downloadCancelled, object: download)
        }

        completedDownloads += 1
        bgTask?.progress.completedUnitCount = Int64(completedDownloads)

        if #available(iOS 26.0, *) {
            if !paused, let task = bgTask as? BGContinuedProcessingTask {
                task.updateTitle(
                    NSLocalizedString("DOWNLOADING"),
                    subtitle: String(format: NSLocalizedString("%i_OF_%i"), completedDownloads, totalDownloads)
                )
            }
        }
    }

    func downloadProgressChanged(download: Download) async {
        if let index = queue[download.chapterIdentifier.sourceKey]?.firstIndex(where: { $0 == download }) {
            queue[download.chapterIdentifier.sourceKey]?[index] = download
        }
        if let block = progressBlocks[download.chapterIdentifier] {
            block(download.progress, download.total)
        }
        NotificationCenter.default.post(name: .downloadProgressed, object: download)
    }
}
