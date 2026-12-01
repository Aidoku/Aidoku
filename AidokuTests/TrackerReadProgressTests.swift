import Foundation
import Testing
@testable import Aidoku

@Suite struct TrackerReadProgressTests {
    @Test func finalChapterUsesOutgoingProgress() throws {
        let state = TrackState(status: .reading, lastReadChapter: 9, totalChapters: 10)
        let update = try #require(TrackerManager.readProgressUpdate(chapter: 10, volume: 2, displayMode: .default, chapterOffset: 0, state: state))
        #expect(update.lastReadChapter == 10)
        #expect(update.status == .completed)
        #expect(update.finishReadDate != nil)
    }

    @Test func positiveOffsetCanAdvancePastPreviousProgress() throws {
        let state = TrackState(status: .reading, lastReadChapter: 9, totalChapters: 10)
        let update = try #require(TrackerManager.readProgressUpdate(chapter: 5, volume: nil, displayMode: .chapter, chapterOffset: 5, state: state))
        #expect(update.lastReadChapter == 10)
        #expect(update.status == .completed)
    }

    @Test func negativeOffsetDoesNotSendAnEmptyUpdate() {
        let state = TrackState(lastReadChapter: 5)
        #expect(TrackerManager.readProgressUpdate(chapter: 6, volume: nil, displayMode: .chapter, chapterOffset: -2, state: state) == nil)
    }

    @Test func volumeModeUsesVolumeEvenWhenChapterIsNumbered() throws {
        let state = TrackState(lastReadChapter: 10, lastReadVolume: 1, totalChapters: 30, totalVolumes: 2)
        let update = try #require(TrackerManager.readProgressUpdate(chapter: 21, volume: 2, displayMode: .volume, chapterOffset: 0, state: state))
        #expect(update.lastReadChapter == nil)
        #expect(update.lastReadVolume == 2)
        #expect(update.status == .completed)
        #expect(TrackerManager.readProgressUpdate(chapter: 21, volume: 1, displayMode: .volume, chapterOffset: 0, state: state) == nil)
    }
}
