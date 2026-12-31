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
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // TODO(macOS-port): share the full UserDefaults.register(defaults:) table with the iOS AppDelegate.
        AppSettings.registerDefaults()

        _ = CoreDataManager.shared

        Task.detached {
            let isiCloudAvailable = FileManager.default.url(forUbiquityContainerIdentifier: nil) != nil
            if !isiCloudAvailable {
                LogManager.logger.info("iCloud unavailable")
            }
            AppSettings.flags.isiCloudAvailable.register(isiCloudAvailable)
        }

        DataLoader.sharedUrlCache.diskCapacity = 0
        ImagePipeline.shared = ImagePipeline {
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

        Task {
            await SourceManager.shared.start()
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
#endif
