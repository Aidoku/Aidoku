//
//  MangaBeeOptions.swift
//  Aidoku
//
//  The switches of MangaBee's own settings page, stored with the rest of the app's
//  preferences so they survive a restart.
//

import Combine
import CoreGraphics
import Foundation

final class MangaBeeOptions: ObservableObject {
    static let shared = MangaBeeOptions()

    private enum Key {
        static let trending = "MangaBee.showTrending"
        static let latest = "MangaBee.showLatest"
        static let newTitles = "MangaBee.showNewTitles"
        static let continueReading = "MangaBee.showContinueReading"
        static let chapterList = "MangaBee.showChapterList"
        static let compactCovers = "MangaBee.compactCovers"
    }

    private let defaults = UserDefaults.standard

    /// The spotlight card and the trending row.
    @Published var showTrending: Bool {
        didSet { store(showTrending, Key.trending) }
    }

    /// The latest updates row.
    @Published var showLatest: Bool {
        didSet { store(showLatest, Key.latest) }
    }

    /// The new titles row.
    @Published var showNewTitles: Bool {
        didSet { store(showNewTitles, Key.newTitles) }
    }

    /// The continue reading row.
    @Published var showContinueReading: Bool {
        didSet { store(showContinueReading, Key.continueReading) }
    }

    /// The list of new chapters at the bottom of the feed.
    @Published var showChapterList: Bool {
        didSet { store(showChapterList, Key.chapterList) }
    }

    /// Smaller covers, so more titles fit on a row.
    @Published var compactCovers: Bool {
        didSet { store(compactCovers, Key.compactCovers) }
    }

    init() {
        showTrending = defaults.object(forKey: Key.trending) as? Bool ?? true
        showLatest = defaults.object(forKey: Key.latest) as? Bool ?? true
        showNewTitles = defaults.object(forKey: Key.newTitles) as? Bool ?? true
        showContinueReading = defaults.object(forKey: Key.continueReading) as? Bool ?? true
        showChapterList = defaults.object(forKey: Key.chapterList) as? Bool ?? true
        compactCovers = defaults.object(forKey: Key.compactCovers) as? Bool ?? false
    }

    private func store(_ value: Bool, _ key: String) {
        defaults.set(value, forKey: key)
    }

    // MARK: Cover sizes

    var cardWidth: CGFloat { compactCovers ? 106 : 124 }
    var cardHeight: CGFloat { compactCovers ? 150 : 174 }
}
