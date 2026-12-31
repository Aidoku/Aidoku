//
//  MacAppDelegate.swift
//  Aidoku (macOS)
//
//  Native macOS counterpart of the iOS `AppDelegate` (App/AppDelegate.swift, iOS-only).
//  It keeps the same type name and the subset of API that shared Core code calls
//  (`UIApplication.shared.appDelegate?.…`), backed by AppKit / SwiftUI state.
//

#if os(macOS)
import AidokuRunner
import AppKit
import Combine
import Nuke
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
#if CANONICAL_BUILD
    static let canonicalID = "app.aidoku.Aidoku"
#else
    static let canonicalID = Bundle.main.bundleIdentifier ?? ""
#endif

    static let isSideloaded = Bundle.main.bundleIdentifier != canonicalID

    /// Set when the SwiftUI app adaptor instantiates the delegate.
    private(set) static weak var shared: AppDelegate?

    // keep in sync with the iOS AppDelegate
    static nonisolated let legacySettingKeys: Set<String> = [
        "Browse.showNsfwSources",
        "Library.pinManga",
        "General.portraitRows",
        "General.landscapeRows"
    ]

    enum LoadingStyle {
        case indefinite
        case progress
    }

    // MARK: Loading indicator state (rendered by MacRootView)

    @Published var isLoadingIndicatorShown = false
    @Published var loadingStyle: LoadingStyle = .indefinite
    @Published var loadingMessage = NSLocalizedString("LOADING_ELLIPSIS")
    @Published var indicatorProgress: Float = 0

    // MARK: Library refresh state (mirrors the iOS TabBarController accessory API)

    @Published var libraryRefreshProgress: Float?

    private var networkObserverId: UUID?

    override init() {
        super.init()
        Self.shared = self
        // Eagerly create the Core Data stack on the main thread before any SwiftUI
        // view task (e.g. the library's source loading) touches it from a background
        // thread. SwiftUI builds the window before applicationDidFinishLaunching, and
        // a background first-init deadlocks the main thread (same race the iOS
        // AppDelegate guards against for PlayCover).
        _ = CoreDataManager.shared
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // keep in sync with the iOS AppDelegate (App/AppDelegate.swift)
        UserDefaults.standard.register(
            defaults: [
                "History.lockHistoryTab": false,

                "Reader.readingMode": "auto",
                "Reader.skipDuplicateChapters": true,
                "Reader.markDuplicateChapters": true,
                "Reader.downsampleImages": false,
                "Reader.upscaleImages": false,
                "Reader.upscaleMaxHeight": 2000,
                "Reader.cropBorders": false,
                "Reader.disableQuickActions": false,
                "Reader.disableDoubleTap": false,
                "Reader.liveText": false,
                "Reader.hideBarsOnSwipe": false,
                "Reader.tapZones": "disabled",
                "Reader.invertTapZones": false,
                "Reader.animatePageTransitions": true,
                "Reader.backgroundColor": "black",
                "Reader.pagesToPreload": 2,
                "Reader.pagedPageLayout": "auto",
                "Reader.pagedPageOffset": false,
                "Reader.splitWideImages": false,
                "Reader.reverseSplitOrder": false,
                "Reader.verticalInfiniteScroll": true,
                "Reader.pillarbox": false,
                "Reader.pillarboxAmount": 15,
                "Reader.pillarboxOrientation": "both",
                "Reader.autoScroll": false,
                "Reader.autoScrollSpeed": 5,
                "Reader.orientation": "device",

                "Reader.textReaderStyle": "scroll",
                "Reader.textFontFamily": "System",
                "Reader.textFontSize": 18,
                "Reader.textLineSpacing": 8,
                "Reader.textHorizontalPadding": 24,
                "Reader.textTheme": "default",
                "Reader.textAppearance": "system"
            ]
        )
        AppSettings.registerDefaults()

        Task.detached {
            let isiCloudAvailable = FileManager.default.url(forUbiquityContainerIdentifier: nil) != nil
            if !isiCloudAvailable {
                LogManager.logger.info("iCloud unavailable")
            }
            AppSettings.flags.isiCloudAvailable.register(isiCloudAvailable)
        }

        DataLoader.sharedUrlCache.diskCapacity = 0
        ImagePipeline.shared = ImagePipeline(delegate: self) {
            let dataLoader: DataLoader = {
                let config = URLSessionConfiguration.default
                config.urlCache = nil
                return DataLoader(configuration: config)
            }()
            let dataCache = try? DataCache(name: "app.aidoku.Aidoku.datacache")
            let imageCache = Nuke.ImageCache()
            dataCache?.sizeLimit = 500 * 1024 * 1024
            imageCache.costLimit = 100 * 1024 * 1024
            $0.dataCache = dataCache
            $0.imageCache = imageCache
            $0.dataLoader = dataLoader
            $0.dataCachePolicy = .storeOriginalData
            $0.isStoringPreviewsInMemoryCache = false
        }

        handleChaptersToBeDeleted()

#if DEBUG
        MacSnapshotHarness.runIfRequested(appDelegate: self)
#endif
        ReaderTemporaryPageStore.removeAllSessions()

        Task {
            await SourceManager.shared.start()
            if AppSettings.flags.libraryRefreshInProgress.get() {
                AppSettings.flags.libraryRefreshInProgress.reset()
            }
            // TODO(macOS-port): background scheduling (NSBackgroundActivityScheduler); refresh-on-launch for now
            await MangaManager.shared.scheduleLibraryRefresh()
        }
    }

    /// Deletes chapters queued for deletion in the last launch (same as iOS).
    private func handleChaptersToBeDeleted() {
        guard
            let data = UserDefaults.standard.data(forKey: "Data.chaptersToBeDeleted"),
            let chapterKeys = try? JSONDecoder().decode([ChapterIdentifier].self, from: data)
        else {
            return
        }
        Task {
            await DownloadManager.shared.delete(chapters: chapterKeys.map {
                .init(sourceKey: $0.sourceKey, mangaKey: $0.mangaKey, chapterKey: $0.chapterKey)
            })
            UserDefaults.standard.removeObject(forKey: "Data.chaptersToBeDeleted")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard let networkObserverId else { return }
        Task {
            await Reachability.shared.unregisterConnectionTypeObserver(networkObserverId)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // MARK: View controller access (used by shared code to present UI)

    var visibleViewController: NSViewController? {
        (NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first)?.contentViewController
    }

    var topViewController: NSViewController? {
        var controller = visibleViewController
        while let presented = controller?.presentedViewControllers?.last {
            controller = presented
        }
        return controller
    }

    // MARK: Reader

    struct ReaderSession: Identifiable {
        /// New per open, so reopening a series' window rebuilds its reader.
        let id = UUID()
        let source: AidokuRunner.Source?
        let manga: AidokuRunner.Manga
        let chapter: AidokuRunner.Chapter
        var startPage: Int?
    }

    /// Open reader windows, keyed by the value their window was opened with.
    @Published private(set) var readerSessions: [UUID: ReaderSession] = [:]
    /// Set to ask MacRootView to open a reader window (only views can call openWindow).
    @Published var pendingReaderWindow: UUID?

    /// Opens the reader in its own window, like Books does. A series that already has a
    /// reader window reuses it: openWindow with an existing value focuses that window.
    func openReader(
        source: AidokuRunner.Source?,
        manga: AidokuRunner.Manga,
        chapter: AidokuRunner.Chapter,
        startPage: Int? = nil
    ) {
        let windowID = readerSessions.first { $0.value.manga.identifier == manga.identifier }?.key ?? UUID()
        readerSessions[windowID] = ReaderSession(source: source, manga: manga, chapter: chapter, startPage: startPage)
        pendingReaderWindow = windowID
    }

    func closeReader(id: UUID) {
        readerSessions[id] = nil
    }

    /// Closes the frontmost window (the reader, when called from it).
    func closeReader() {
        NSApp.keyWindow?.performClose(nil)
    }

    // MARK: Navigation routing (set by MacRootView)

    /// Coordinator of the sidebar section currently shown.
    weak var activeCoordinator: NavigationCoordinator?

    /// A sidebar section requested by shared code (e.g. "search for this title").
    @Published var requestedSection: String?
    @Published var pendingSearchQuery: String?

    func search(for query: String?) {
        pendingSearchQuery = query
        requestedSection = "search"
    }

    /// Opens source deep links (manga / listing) in the active navigation stack.
    func handleDeepLink(url: URL) async -> Bool {
        guard
            let coordinator = activeCoordinator,
            let targetUrl = (url as NSURL).resourceSpecifier
        else { return false }

        let allSources = await SourceManager.shared.getLoadedSources()

        var targetSource: AidokuRunner.Source?
        var finalUrl: String?
        for source in allSources {
            for sourceUrl in source.urls {
                if let url = (sourceUrl as NSURL).resourceSpecifier, targetUrl.hasPrefix(url) {
                    targetSource = source
                    finalUrl = "\(URL(string: url)?.scheme ?? "https"):\(targetUrl)"
                    break
                }
            }
            if targetSource != nil { break }
        }
        guard let targetSource, let finalUrl else { return false }

        do {
            let link = try await targetSource.handleDeepLink(url: finalUrl)
            if let mangaId = link?.mangaKey {
                guard let manga = try? await targetSource.getMangaUpdate(
                    manga: AidokuRunner.Manga(sourceKey: targetSource.id, key: mangaId, title: ""),
                    needsDetails: true,
                    needsChapters: false
                ) else {
                    return false
                }
                coordinator.push(MangaView(
                    source: targetSource,
                    manga: manga,
                    path: coordinator,
                    chapterKey: link?.chapterKey,
                    openAction: .read
                ))
                return true
            }
            // TODO(macOS-port): open source listings once Browse is ported.
        } catch {
            LogManager.logger.error("Failed to handle source deep link: \(error.localizedDescription)")
        }
        return false
    }

    // MARK: Migration

    func migrateSettings() {
        // TODO(macOS-port): port the iOS AppDelegate.migrateSettings() body once
        // LibraryViewModel is available on macOS. Fresh macOS installs have no legacy keys.
    }

    // MARK: Loading indicator

    func showLoadingIndicator(
        style: LoadingStyle = .indefinite,
        message: String = NSLocalizedString("LOADING_ELLIPSIS"),
        completion: (() -> Void)? = nil
    ) {
        loadingStyle = style
        loadingMessage = message
        indicatorProgress = 0
        isLoadingIndicatorShown = true
        completion?()
    }

    func updateLoadingIndicator(progress: Float) {
        indicatorProgress = progress
    }

    func hideLoadingIndicator(completion: (() -> Void)? = nil) async {
        isLoadingIndicatorShown = false
        completion?()
    }

    // MARK: Library refresh

    func showLibraryRefreshView() {
        libraryRefreshProgress = 0
    }

    func setLibraryRefreshProgress(_ progress: Float) {
        libraryRefreshProgress = progress
    }

    func hideAccessoryView() {
        libraryRefreshProgress = nil
    }

    // MARK: Alerts

    func handleSourceMigration(source: AidokuRunner.Source) {
        // TODO(macOS-port): port the iOS id-migration flow (needs MigrateResultsView on macOS).
        presentAlert(
            title: NSLocalizedString("SOURCE_BREAKING_CHANGE"),
            message: NSLocalizedString("SOURCE_BREAKING_CHANGE_TEXT")
        )
    }

    func presentAlert(
        title: String,
        message: String? = nil,
        actions: [UIAlertAction] = [],
        completion: (() -> Void)? = nil
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message ?? ""

        let actions = actions.isEmpty
            ? [UIAlertAction(title: NSLocalizedString("OK"), style: .cancel)]
            : actions
        // NSAlert shows the first button as default; put the cancel action last.
        let ordered = actions.filter { $0.style != .cancel } + actions.filter { $0.style == .cancel }
        for action in ordered {
            let button = alert.addButton(withTitle: action.title ?? "")
            button.isEnabled = action.isEnabled
            if action.style == .destructive {
                button.hasDestructiveAction = true
            }
            if action.style == .cancel {
                button.keyEquivalent = "\u{1b}"
            }
        }

        let handle: (NSApplication.ModalResponse) -> Void = { response in
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            if ordered.indices.contains(index) {
                let action = ordered[index]
                action.handler?(action)
            }
            completion?()
        }

        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }
}
extension AppDelegate: ImagePipeline.Delegate {
    // same as iOS: page-processor requests receive raw data, which may not decode as an image
    nonisolated func imageDecoder(for context: ImageDecodingContext, pipeline: ImagePipeline) -> (any ImageDecoding)? {
        if context.request.userInfo[.processesKey] as? Bool == true {
            ImageDecoders.Empty.init()
        } else {
            pipeline.configuration.makeImageDecoder(context)
        }
    }
}
#endif
