//
//  MigrationSupport.swift
//  Aidoku
//
//  Created by Amqx on 12/25/26.
//

import AidokuRunner
import UIKit

/// Sources freeze if we run too many requests concurrently, so searches share a limit.
///
/// Requests from a cancelled search keep their slot until the source responds,
/// so a resumed or replaced search can't exceed the limit.
actor MigrationSearcher {
    static let maxConcurrentRequests = 3

    private var activeRequests = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func search(source: AidokuRunner.Source, query: String) async -> AidokuRunner.MangaPageResult? {
        guard !Task.isCancelled else { return nil }
        await acquireSlot()
        defer { releaseSlot() }
        guard !Task.isCancelled else { return nil }
        let result = try? await source.getSearchMangaList(query: query, page: 1, filters: [])
        return Task.isCancelled ? nil : result
    }

    private func acquireSlot() async {
        if activeRequests < Self.maxConcurrentRequests {
            activeRequests += 1
        } else {
            // the finished request hands its slot over, so the active count doesn't change
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    private func releaseSlot() {
        if waiters.isEmpty {
            activeRequests -= 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}

/// Progress is reported from separate tasks, so updates can arrive late or out of order.
@MainActor
final class MigrationProgressReporter {
    private var progress: Float = 0
    private var isFinished = false

    func report(_ newProgress: Float) {
        guard !isFinished, newProgress > progress else { return }
        progress = newProgress
        UIApplication.shared.appDelegate?.indicatorProgress = newProgress
    }

    func finish() {
        isFinished = true
    }
}

enum MigrationFailure {
    static func message(for series: [AidokuRunner.Manga]) -> String {
        let maxTitles = 5
        var lines = series.prefix(maxTitles).map(\.title)
        if series.count > maxTitles {
            lines.append("…")
        }
        return String(format: NSLocalizedString("MIGRATION_FAILED_%i_TEXT"), series.count)
            + "\n\n"
            + lines.joined(separator: "\n")
    }
}
