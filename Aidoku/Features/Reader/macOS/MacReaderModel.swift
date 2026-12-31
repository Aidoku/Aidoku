//
//  MacReaderModel.swift
//  Aidoku (macOS)
//
//  State + logic for the native macOS reader. Page lists come from the shared
//  ReaderPagedViewModel; chapter navigation, reading-mode resolution and history
//  tracking mirror ReaderViewController (iOS) so both platforms behave the same.
//

#if os(macOS)
import AidokuRunner
import Combine
import SwiftUI

@MainActor
final class MacReaderModel: ObservableObject {
    enum LayoutMode: Equatable {
        /// One page (or a two-page spread) at a time: rtl, ltr, vertical.
        case paged
        /// Continuous vertical strip: webtoon, continuous.
        case strip
    }

    enum LoadState: Equatable {
        case loading
        case loaded
        case failed
    }

    let source: AidokuRunner.Source?
    let manga: AidokuRunner.Manga

    @Published private(set) var chapter: AidokuRunner.Chapter
    @Published private(set) var chapterList: [AidokuRunner.Chapter]
    @Published private(set) var pages: [Page] = []
    @Published private(set) var loadState: LoadState = .loading
    @Published private(set) var readingMode: ReadingMode = .rtl
    /// 1-based index of the first visible page.
    @Published private(set) var currentPage = 1
    /// Page the view should scroll/flip to after a chapter load (consumed by the view).
    @Published var pendingJump: Int?

    let pageLoader: MacPageLoader
    private let pagedViewModel: ReaderPagedViewModel
    private let temporaryPageStore = ReaderTemporaryPageStore()

    private var forceStartPage: Int?
    private var chaptersToMark: [AidokuRunner.Chapter] = []
    private var chaptersToRemoveDownload: [AidokuRunner.Chapter] = [] {
        didSet {
            // persist so queued deletions survive app termination (same key as iOS)
            if chaptersToRemoveDownload.isEmpty {
                UserDefaults.standard.removeObject(forKey: "Data.chaptersToBeDeleted")
            } else {
                let data = try? JSONEncoder().encode(chaptersToRemoveDownload.map {
                    ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: $0.key)
                })
                UserDefaults.standard.set(data, forKey: "Data.chaptersToBeDeleted")
            }
        }
    }
    private var sessionStartDate: Date? = .now
    private var sessionReadPages: Set<Int> = []
    private var sessionLastInteraction: Date?
    private var cancellables: Set<AnyCancellable> = []

    var layoutMode: LayoutMode {
        switch readingMode {
            case .rtl, .ltr, .vertical: .paged
            case .webtoon, .continuous: .strip
        }
    }

    var totalPages: Int { pages.count }

    var title: String {
        if let number = chapter.chapterNumber {
            String(format: NSLocalizedString("CHAPTER_X"), number)
        } else if let volume = chapter.volumeNumber {
            String(format: NSLocalizedString("VOLUME_X"), volume)
        } else {
            chapter.title ?? manga.title
        }
    }

    var subtitle: String? {
        if chapter.chapterNumber != nil, let volume = chapter.volumeNumber {
            String(format: NSLocalizedString("VOLUME_X"), volume)
        } else {
            manga.title
        }
    }

    private var readingModeKey: String { "Reader.readingMode.\(manga.identifier)" }

#if DEBUG
    /// Snapshot harness hooks: canned pages, a fixed reading mode, and no history writes.
    static var debugPages: [Page]?
    static var debugReadingMode: ReadingMode?
    static var debugDisablesHistory = false
#endif

    private var recordsHistory: Bool {
#if DEBUG
        if Self.debugDisablesHistory { return false }
#endif
        return !AppSettings.general.incognitoMode.get()
    }

    init(source: AidokuRunner.Source?, manga: AidokuRunner.Manga, chapter: AidokuRunner.Chapter, startPage: Int?) {
        self.source = source
        self.manga = manga
        self.chapter = chapter
        self.chapterList = manga.chapters ?? []
        self.forceStartPage = startPage
        self.chaptersToMark = [chapter]
        self.pagedViewModel = ReaderPagedViewModel(source: source, manga: manga, temporaryPageStore: temporaryPageStore)
        self.pageLoader = MacPageLoader(source: source, temporaryPageStore: temporaryPageStore)

        UserDefaults.standard.register(defaults: [readingModeKey: "default"])
        resolveReadingMode()

        NotificationCenter.default.publisher(for: Notification.Name(readingModeKey))
            .merge(with: NotificationCenter.default.publisher(for: Notification.Name("Reader.readingMode")))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.resolveReadingMode() }
            .store(in: &cancellables)
    }

    // MARK: Loading

    func start() async {
        if chapterList.isEmpty {
            await loadChapterList()
        }
        await load(chapter: chapter)
    }

    private func loadChapterList() async {
        let updated = try? await source?.getMangaUpdate(manga: manga, needsDetails: false, needsChapters: true)
        chapterList = updated?.chapters ?? []
    }

    private func load(chapter: AidokuRunner.Chapter) async {
        loadState = .loading
        pages = []
        pageLoader.reset()
        var loadedPages: [Page]
#if DEBUG
        if let debugPages = Self.debugPages {
            loadedPages = debugPages
        } else {
            await pagedViewModel.loadPages(chapter: chapter)
            loadedPages = pagedViewModel.pages
        }
#else
        await pagedViewModel.loadPages(chapter: chapter)
        loadedPages = pagedViewModel.pages
#endif
        guard chapter == self.chapter else { return } // chapter changed while loading
        pages = loadedPages
        guard !pages.isEmpty else {
            loadState = .failed
            return
        }
        loadState = .loaded

        // resume position: explicit start page, else stored progress (unless completed)
        let startPage: Int
        if let forceStartPage {
            startPage = forceStartPage
            self.forceStartPage = nil
        } else {
            let (completed, progress) = CoreDataManager.shared.getProgress(
                chapterId: chapterIdentifier(for: chapter)
            )
            startPage = (!completed ? progress : nil) ?? 1
        }
        let page = max(1, min(startPage, pages.count))
        currentPage = page
        pendingJump = page
        sessionReadPages = [page]
        preloadNextChapterIfNeeded()
    }

    func retry() async {
        await load(chapter: chapter)
    }

    private func preloadNextChapterIfNeeded() {
        guard let next = nextChapter() else { return }
        Task { await pagedViewModel.preload(chapter: next) }
    }

    // MARK: Reading mode (mirrors ReaderViewController.setReadingMode)

    func resolveReadingMode() {
#if DEBUG
        if let debugReadingMode = Self.debugReadingMode {
            readingMode = debugReadingMode
            return
        }
#endif
        readingMode = Self.readingMode(
            for: UserDefaults.standard.string(forKey: readingModeKey),
            manga: manga
        )
    }

    private static func readingMode(for mode: String?, manga: AidokuRunner.Manga) -> ReadingMode {
        switch mode {
            case "rtl": return .rtl
            case "ltr": return .ltr
            case "vertical": return .vertical
            case "scroll", "webtoon": return .webtoon
            case "continuous": return .continuous
            case "default":
                let defaultMode = UserDefaults.standard.string(forKey: "Reader.readingMode")
                return readingMode(for: defaultMode == "default" ? "auto" : defaultMode, manga: manga)
            default: // auto
                let viewerMode: ReadingMode? = switch manga.viewer {
                    case .rightToLeft: .rtl
                    case .leftToRight: .ltr
                    case .vertical: .vertical
                    case .webtoon: .webtoon
                    case .unknown: nil
                }
                if let viewerMode {
                    return viewerMode
                }
                if CoreDataManager.shared.hasManga(mangaId: manga.identifier) {
                    let sourceMode = CoreDataManager.shared.getMangaSourceReadingMode(mangaId: manga.identifier)
                    return ReadingMode(rawValue: sourceMode) ?? .rtl
                }
                return .rtl
        }
    }

    /// Sets this series' reading mode override ("default" clears it).
    func setReadingMode(_ value: String) {
        UserDefaults.standard.set(value, forKey: readingModeKey)
        resolveReadingMode()
    }

    var readingModeSetting: String {
        UserDefaults.standard.string(forKey: readingModeKey) ?? "default"
    }

    // MARK: Page tracking (mirrors ReaderViewController.setCurrentPages)

    func setCurrentPages(_ range: ClosedRange<Int>) {
        guard totalPages > 0 else { return }
        sessionLastInteraction = .now
        for page in range where page >= 1 && page <= totalPages {
            sessionReadPages.insert(page)
        }
        let page = max(1, min(range.lowerBound, totalPages))
        if page != currentPage {
            currentPage = page
        }
        if range.upperBound >= totalPages {
            setCompleted()
        }
    }

    private func setCompleted() {
        guard recordsHistory else { return }
        let chapters = chaptersToMark
        let mangaId = manga.identifier
        Task {
            await HistoryManager.shared.addHistory(mangaId: mangaId, chapters: chapters)
        }
        if AppSettings.downloads.deleteDownloadAfterReading.get(), !chaptersToRemoveDownload.contains(chapter) {
            chaptersToRemoveDownload.append(chapter)
        }
    }

    private func chapterIdentifier(for chapter: AidokuRunner.Chapter) -> ChapterIdentifier {
        ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
    }

    func updateReadPosition(chapter: AidokuRunner.Chapter? = nil, page: Int? = nil, total: Int? = nil) async {
        let chapter = chapter ?? self.chapter
        let page = page ?? currentPage
        let total = total ?? totalPages
        guard recordsHistory, total > 0 else { return }

        let chapterId = chapterIdentifier(for: chapter)
        let (completed, progress) = await CoreDataManager.shared.container.performBackgroundTask { @Sendable context in
            CoreDataManager.shared.getProgress(chapterId: chapterId, context: context)
        }
        // don't add history if there is none and we're at the first page
        if page == 1 && !(completed || progress != nil) {
            return
        }
        await HistoryManager.shared.setProgress(
            chapterId: chapterId,
            chapter: chapter,
            progress: page,
            totalPages: total,
            completed: completed
        )
        await saveReadingSession(chapter: chapter)
    }

    private func saveReadingSession(chapter: AidokuRunner.Chapter) async {
        guard let sessionStartDate else { return }
        let pagesRead = sessionReadPages.count
        if pagesRead > 0 && sessionLastInteraction != nil {
            await HistoryManager.shared.addSession(
                chapterId: chapterIdentifier(for: chapter),
                data: .init(startDate: sessionStartDate, endDate: .now, pagesRead: pagesRead)
            )
        }
        self.sessionStartDate = nil
    }

    /// Persist progress and pending download deletions; call when the reader closes.
    func finish() async {
        if !chaptersToRemoveDownload.isEmpty {
            let identifiers = chaptersToRemoveDownload.map { chapterIdentifier(for: $0) }
            chaptersToRemoveDownload = []
            await DownloadManager.shared.delete(chapters: identifiers)
        }
        await updateReadPosition()
        await temporaryPageStore.removeAll()
    }

    // MARK: Chapter navigation (mirrors ReaderViewController)

    func open(chapter newChapter: AidokuRunner.Chapter, startPage: Int? = nil) {
        guard newChapter != chapter else { return }
        let oldChapter = chapter
        let oldPage = currentPage
        let oldTotal = totalPages
        Task {
            await updateReadPosition(chapter: oldChapter, page: oldPage, total: oldTotal)
            sessionStartDate = .now
            sessionLastInteraction = nil
        }
        chapter = newChapter
        chaptersToMark = [newChapter]
        forceStartPage = startPage
        Task { await load(chapter: newChapter) }
    }

    func goToNextChapter() {
        if let next = nextChapter() {
            open(chapter: next, startPage: 1)
        }
    }

    func goToPreviousChapter() {
        if let previous = previousChapter() {
            // start at the last page when moving backwards
            open(chapter: previous, startPage: Int.max)
        }
    }

    private func areDuplicates(_ a: AidokuRunner.Chapter, _ b: AidokuRunner.Chapter) -> Bool {
        a.chapterNumber == b.chapterNumber
            && a.volumeNumber == b.volumeNumber
            && (!(a.chapterNumber == nil && a.volumeNumber == nil) || a.title == b.title)
    }

    private func isReadable(_ chapter: AidokuRunner.Chapter) -> Bool {
        !chapter.locked || DownloadManager.shared.getDownloadStatus(for: chapterIdentifier(for: chapter)) == .finished
    }

    private func findBestChapterMatch(from index: Int, step: Int) -> AidokuRunner.Chapter {
        let firstCandidate = chapterList[index]
        let currentScanlators = Set(chapter.scanlators ?? [])
        var i = index
        while i >= 0 && i < chapterList.count {
            let next = chapterList[i]
            guard areDuplicates(next, firstCandidate) else { break }
            let nextScanlators = Set(next.scanlators ?? [])
            let scanlatorMatch = currentScanlators.isEmpty
                ? nextScanlators.isEmpty
                : !currentScanlators.isDisjoint(with: nextScanlators)
            if isReadable(next) && scanlatorMatch {
                return next
            }
            i += step
        }
        return firstCandidate
    }

    /// Chapter lists are sorted newest-first, so the next chapter has a lower index.
    func nextChapter() -> AidokuRunner.Chapter? {
        guard var index = chapterList.firstIndex(of: chapter) else { return nil }
        let skipDuplicates = UserDefaults.standard.bool(forKey: "Reader.skipDuplicateChapters")
        let markDuplicates = UserDefaults.standard.bool(forKey: "Reader.markDuplicateChapters")
        index -= 1
        var nextChapterInList: AidokuRunner.Chapter?
        while index >= 0 {
            let candidate = chapterList[index]
            if isReadable(candidate) {
                let isDuplicate = areDuplicates(candidate, chapter)
                if nextChapterInList == nil {
                    nextChapterInList = candidate
                }
                if markDuplicates && isDuplicate && !chaptersToMark.contains(candidate) {
                    chaptersToMark.append(candidate)
                }
                if !isDuplicate {
                    return skipDuplicates ? findBestChapterMatch(from: index, step: -1) : nextChapterInList
                } else if !skipDuplicates && !markDuplicates {
                    return candidate
                }
            }
            index -= 1
        }
        return nil
    }

    func previousChapter() -> AidokuRunner.Chapter? {
        guard var index = chapterList.firstIndex(of: chapter) else { return nil }
        let markDuplicates = UserDefaults.standard.bool(forKey: "Reader.markDuplicateChapters")
        index += 1
        while index < chapterList.count {
            let candidate = chapterList[index]
            if isReadable(candidate) {
                if !areDuplicates(candidate, chapter) {
                    return findBestChapterMatch(from: index, step: 1)
                }
                if markDuplicates && !chaptersToMark.contains(candidate) {
                    chaptersToMark.append(candidate)
                }
            }
            index += 1
        }
        return nil
    }
}
#endif
