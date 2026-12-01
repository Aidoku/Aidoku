import Foundation
import Testing
@testable import Aidoku

@Suite struct PageTrackerQueueTests {
    private func update(chapter: String, page: Int, failures: Int = 0) -> PageTrackUpdate {
        PageTrackUpdate(
            trackerId: "komga",
            trackId: "series",
            chapterId: .init(sourceKey: "source", mangaKey: "manga", chapterKey: chapter),
            progress: .init(completed: false, page: page),
            failCount: failures
        )
    }

    @Test func acknowledgesOnlyTheProgressActuallySent() {
        let sent = update(chapter: "1", page: 2)
        let other = update(chapter: "2", page: 1)
        let newer = update(chapter: "1", page: 3)
        var state = TrackerManager.TrackingState(pendingPageUpdates: [other, newer])

        state.finishBatch([sent], retries: [:])
        #expect(state.pendingPageUpdates == [other, newer])
        state.finishBatch([other, newer], retries: [:])
        #expect(state.pendingPageUpdates.isEmpty)
    }

    @Test func retriesOnlyFailuresThatHaveNotBeenReplaced() throws {
        let sent = update(chapter: "1", page: 2)
        let newer = update(chapter: "1", page: 3)
        let failed = update(chapter: "2", page: 7)
        let retry = update(chapter: "2", page: 7, failures: 1)
        var state = TrackerManager.TrackingState(pendingPageUpdates: [failed, newer])

        state.finishBatch([sent, failed], retries: [sent: update(chapter: "1", page: 2, failures: 1), failed: retry])
        let persisted = try JSONEncoder().encode(state)
        let restored = try JSONDecoder().decode(TrackerManager.TrackingState.self, from: persisted)
        #expect(restored.pendingPageUpdates == [retry, newer])
    }
}
