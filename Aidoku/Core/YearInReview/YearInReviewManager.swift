//
//  YearInReviewManager.swift
//  Aidoku
//
//  Created by skitty on 11/29/26.
//

import Combine
import Nuke
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

@MainActor
final class YearInReviewManager: ObservableObject {
    static let shared = YearInReviewManager()

    @Published private(set) var snapshot: YearInReviewSnapshot?
    @Published private(set) var hasAvailableSnapshot = false
    var summary: YearInReviewSummary? { snapshot?.summary }
    var isAvailable: Bool { hasAvailableSnapshot && summary != nil }

    private let store = YearInReviewStore()
    private var generateTask: Task<Void, Never>?
    private var nextAttempt: TimeInterval = 0
    private var hasExpired = false
    private var expirationTask: Task<Void, Never>?
    private var timeChangeObserver: AnyCancellable?
    private var generationSuspended = false // prevents automatic regeneration until the next app launch
    private var isClearing = false

    private init() {
        timeChangeObserver = NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateAvailability() }
    }

    // update isAvailable and the current snapshot published variables
    func refresh() async {
        guard !generationSuspended else {
            updateAvailability()
            return
        }
        if snapshot == nil {
            do {
                let saved = try await store.load()
                guard !generationSuspended else { return }
                if snapshot == nil {
                    snapshot = saved
                }
            } catch {
                LogManager.logger.info("YearInReview loading failed: \(error)")
            }
        }
        updateAvailability()
    }

    // create year in review snapshot if available and not already saved
    func generateIfAvailable() async {
        updateAvailability()
        guard !generationSuspended, snapshot == nil else { return }
        if let generateTask {
            await generateTask.value
            return
        }
        let task = Task {
            defer {
                updateAvailability()
                generateTask = nil
            }
            do {
                let saved = try await generate()
                try Task.checkCancellation()
                if let saved {
                    snapshot = saved
                }
            } catch {
                if !Task.isCancelled {
                    LogManager.logger.info("YearInReview check failed: \(error)")
                }
            }
        }
        generateTask = task
        await task.value
    }

    // remove saved review and prevent automatic regeneration until the next app launch
    func clear() async {
        guard !isClearing else { return }
        isClearing = true
        defer { isClearing = false }
        generationSuspended = true
        if let generateTask {
            generateTask.cancel()
            await generateTask.value
        }
        guard !Task.isCancelled else { return }
        await store.clear()
        snapshot = nil
        updateAvailability()
    }

    func loadShareImageData(for summary: YearInReviewSummary) async throws -> [Data] {
        try await store.loadShareImageData(for: summary)
    }

    private func generate() async throws -> YearInReviewSnapshot? {
        if let existing = try await store.load() {
            return existing
        }
        guard
            YearInReviewConfiguration.canGenerate(at: .now),
            !hasExpired,
            YearInReviewMonotonicTime.now() >= nextAttempt
        else {
            return nil
        }

        nextAttempt = YearInReviewMonotonicTime.now() + 5 * 60
        let verifiedDate = try await YearInReviewServerClock().now() // verify with server to avoid device clock manipulation
        let start = YearInReviewMonotonicTime.now()

        guard YearInReviewConfiguration.canGenerate(at: verifiedDate) else {
            hasExpired = verifiedDate >= YearInReviewConfiguration.availabilityEnd
            nextAttempt = start + 6 * 60 * 60
            return nil
        }

        try Task.checkCancellation()
        let timeZone = TimeZone.current
        let summary = try await YearInReviewBuilder.buildSummary(timeZone: timeZone)
        try Task.checkCancellation()

        let generatedAt = verifiedDate.addingTimeInterval(max(0, YearInReviewMonotonicTime.now() - start))
        guard YearInReviewConfiguration.canGenerate(at: generatedAt) else {
            hasExpired = generatedAt >= YearInReviewConfiguration.availabilityEnd
            return nil
        }

        let snapshot = YearInReviewSnapshot(summary: summary, timeZone: timeZone, generatedAt: generatedAt)
        return try await store.save(snapshot)
    }

    private func updateAvailability() {
        expirationTask?.cancel()
        expirationTask = nil

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = Date()
        hasAvailableSnapshot = snapshot != nil && now < YearInReviewConfiguration.availabilityEnd

        guard hasAvailableSnapshot else { return }
        let delay = min(max(0, YearInReviewConfiguration.availabilityEnd.timeIntervalSince(now)), 24 * 60 * 60)
        expirationTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return
            }
            self?.updateAvailability()
        }
    }
}

// actor for disk io relating to year in review data
actor YearInReviewStore {
    static let directory = FileManager.default.applicationSupportDirectory.appendingPathComponent("YearInReview", isDirectory: true)

    private static var file: URL { directory.appendingPathComponent("2026.json") }

    private struct VersionHeader: Decodable {
        let version: Int?
    }

    func load() throws -> YearInReviewSnapshot? {
        guard Self.file.exists else { return nil }
        let data = try Data(contentsOf: Self.file)
        let decoder = JSONDecoder()
        guard try decoder.decode(VersionHeader.self, from: data).version == YearInReviewConfiguration.version else {
            return nil
        }
        let snapshot = try decoder.decode(YearInReviewSnapshot.self, from: data)
        guard snapshot.year == YearInReviewConfiguration.year else {
            throw YearInReviewStoreError.incompatibleSnapshot
        }
        return snapshot
    }

    // save snapshot along with asset files (cover and share images)
    func save(_ snapshot: YearInReviewSnapshot) async throws -> YearInReviewSnapshot {
        let oldAssets = Self.directory.appendingPathComponent("assets", isDirectory: true).contents
        var saved = false
        defer {
            if saved {
                oldAssets.forEach { $0.removeItem() }
            }
        }
        guard let summary = snapshot.summary else {
            try saveSnapshotFile(snapshot)
            saved = true
            return snapshot
        }

        guard let timeZone = TimeZone(identifier: snapshot.timeZoneIdentifier) else {
            throw YearInReviewStoreError.incompatibleSnapshot
        }
        let start = YearInReviewMonotonicTime.now()
        let relativeDirectory = "assets/\(UUID().uuidString)"
        let assetsDirectory = Self.directory.appendingPathComponent(relativeDirectory, isDirectory: true)
        assetsDirectory.createDirectory()
        defer {
            if !saved {
                assetsDirectory.removeItem()
            }
        }
        var archivedSummary = try await Self.downloadCovers(summary, to: assetsDirectory)
        try Task.checkCancellation()

#if os(macOS)
        // TODO(macOS-port): YearInReviewRecapImage (share-image renderer) is UIKit-only for now.
        let images: [Data] = []
#else
        let images = try await YearInReviewRecapImage.generatePNGData(summary: archivedSummary, timeZone: timeZone)
#endif
        try Task.checkCancellation()
        guard images.count == 3, images.allSatisfy({ !$0.isEmpty }) else {
            throw YearInReviewStoreError.invalidShareImages
        }
        var shareImagePaths: [String] = []
        for (index, data) in images.enumerated() {
            let path = "\(relativeDirectory)/share-\(index).png"
            try data.write(to: Self.directory.appendingPathComponent(path), options: .atomic)
            shareImagePaths.append(path)
        }
        archivedSummary.shareImagePaths = shareImagePaths

        let archived = YearInReviewSnapshot(
            summary: archivedSummary,
            timeZone: timeZone,
            generatedAt: snapshot.generatedAt.addingTimeInterval(max(0, YearInReviewMonotonicTime.now() - start))
        )

        try Task.checkCancellation()
        try saveSnapshotFile(archived)
        saved = true
        return archived
    }

    func clear() {
        if Self.directory.exists {
            Self.directory.removeItem()
        }
    }

    func loadShareImageData(for summary: YearInReviewSummary) throws -> [Data] {
        try summary.shareImagePaths.map { path in
            try Data(contentsOf: assetURL(for: path))
        }
    }

    private func assetURL(for path: String) throws -> URL {
        guard
            !path.isEmpty,
            !path.hasPrefix("/"),
            !path.contains("\\"),
            URL(string: path)?.scheme == nil,
            !path.split(separator: "/").contains("..")
        else {
            throw YearInReviewStoreError.invalidAssetPath
        }
        let root = Self.directory.standardizedFileURL.resolvingSymlinksInPath()
        let url = root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(root.path.hasSuffix("/") ? root.path : root.path + "/") else {
            throw YearInReviewStoreError.invalidAssetPath
        }
        return url
    }

    private func saveSnapshotFile(_ snapshot: YearInReviewSnapshot) throws {
        Self.directory.createDirectory()
        let encoder = JSONEncoder()
        let data = try encoder.encode(snapshot)
        try Task.checkCancellation()
        try data.write(to: Self.file, options: .atomic)
    }
}

private extension YearInReviewStore {
    struct Cover: Hashable {
        let id: MangaIdentifier
        let url: URL
    }

    nonisolated static func downloadCovers(_ summary: YearInReviewSummary, to directory: URL) async throws -> YearInReviewSummary {
        var covers: [Cover: URL] = [:]
        var attempted = Set<Cover>()
        for series in summary.allSeries {
            try Task.checkCancellation()
            guard let url = series.coverUrl else { continue }
            let cover = Cover(id: series.id, url: url)
            guard attempted.insert(cover).inserted else { continue }

            let request: ImageRequest
            let localURL = url.toAidokuFileUrl() ?? url
            if localURL.isFileURL {
                request = ImageRequest(url: localURL)
            } else {
                guard let source = await SourceManager.shared.source(for: series.id.sourceKey) else {
                    try Task.checkCancellation()
                    continue
                }
                let urlRequest = await source.getModifiedImageRequest(url: url, context: nil)
                request = ImageRequest(
                    urlRequest: urlRequest,
                    processors: source.features.processesCovers ? [CoverInterceptorProcessor(source: source)] : [],
                    userInfo: [.processesKey: source.features.processesCovers]
                )
            }

            let image: UIImage
            do {
                image = try await ImagePipeline.shared.image(for: request)
            } catch {
                try Task.checkCancellation()
                LogManager.logger.info("YearInReview cover download failed for \(series.id): \(error)")
                continue
            }
            try Task.checkCancellation()
            // convert to png (gif covers will lose animation)
            guard let data = image.pngData() else { continue }
            let file = directory.appendingPathComponent("\(UUID().uuidString).png")
            try data.write(to: file, options: .atomic)
            covers[cover] = file
        }

        try Task.checkCancellation()

        func archived(_ series: YearInReviewSummary.Series) -> YearInReviewSummary.Series {
            .init(
                id: series.id,
                title: series.title,
                coverUrl: series.coverUrl.flatMap { covers[Cover(id: series.id, url: $0)] },
                minutesRead: series.minutesRead
            )
        }

        return summary.mapSeries(archived)
    }
}

enum YearInReviewStoreError: Error {
    case incompatibleSnapshot
    case invalidAssetPath
    case invalidShareImages
}
