# Aidoku native macOS port: porting notes

Branch: `macOS-native`. See `CLAUDE.md` for the ground rules (native macOS SDK, no Catalyst,
iOS must not regress, all macOS changes additive/gated).

## Stage 1: native build compiles (DONE)

| Check | Result |
|---|---|
| `xcodebuild -scheme Aidoku -destination 'platform=macOS' … CODE_SIGNING_ALLOWED=NO build` | **BUILD SUCCEEDED** |
| Product | `dd-mac/Build/Products/Debug/Aidoku.app`: Mach-O arm64, `LC_BUILD_VERSION platform MACOS minos 26.0`, `DTPlatformName=macosx` |
| Smoke launch | App starts and stays running (NavigationSplitView shell) |
| iOS Simulator regression build (iPhone 17) | **BUILD SUCCEEDED** |

> **Product path note:** Xcode writes macOS products to `Build/Products/Debug/`, not
> `Debug-macosx/`, because `EFFECTIVE_PLATFORM_NAME` is empty for macOS. A
> `Debug-macosx/` directory never appears in a correct native build. Any `Debug-iphoneos/`
> under `dd-mac/` is left over from the old fake build (when the target forced `SDKROOT=iphoneos`).
> To verify a native build, run `vtool -show-build dd-mac/Build/Products/Debug/Aidoku.app/Contents/MacOS/Aidoku`
> and check that it reports `platform MACOS`.

### Build-setting changes (`Aidoku.xcodeproj/project.pbxproj`, app target Debug + Release)
- `SDKROOT = iphoneos` → `SDKROOT = auto`. The project level never set SDKROOT; the target override is
  what made macOS destinations silently build for iphoneos.
- `SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx"`.
- `MACOSX_DEPLOYMENT_TARGET = 26.0`. This was a deliberate choice: the code is full of `if #available(iOS NN, *)`,
  and the `*` makes macOS take the "new" branch. A macOS 26 floor guarantees those branches are valid.
  We can lower it later if needed, but that means auditing every `#available`.
- `INFOPLIST_KEY_LSSupportsOpeningDocumentsInPlace[sdk=macosx*] = YES`. macOS rejects `NO` at build time.
- Package products **AsyncDisplayKit (Texture)** and **Gifu** get `platformFilters = (ios, maccatalyst)`, so they
  are linked only on iOS/Catalyst. Neither supports AppKit.
- `SUPPORTS_MACCATALYST` was left untouched (it resolves to `NO`, both before and after).

### Mac Catalyst / "Designed for iPad"
- The orchestrator baseline said Catalyst builds. In this checkout, before any changes, `-showdestinations`
  offered no Mac Catalyst destination, only *Designed for [iPad,iPhone]*, and `SUPPORTS_MACCATALYST = NO`.
  So Catalyst wasn't buildable at baseline either. CLAUDE.md says it must stay off, so I made no change.
- Now that the target natively supports macOS, Xcode stops offering "Designed for iPad" for this target.
  This is intended, since the deliverable is the native app.

### How the macOS build is assembled
1. **Per-file platform filters (`macos-excluded.txt`).** UIKit-only UI files (view controllers, Texture nodes,
   UIKit cells, `UIViewRepresentable`s, plus SwiftUI views that depend on them) compile only for iOS/Catalyst.
   They are listed in `macos-excluded.txt` (paths relative to `Aidoku/`) and written into the synchronized
   group's `platformFiltersByRelativePath` by `python3 scripts/sync-macos-exclusions.py`.
   **No iOS source was deleted or changed in behavior. Excluded files are untouched.**
   - 222 of 498 Swift files are currently excluded. Breakdown: Features/Settings 40, Features/Reader 40,
     Features/Source 37, App/Common 34, Features/Manga 15, Features/Browse 14, Extensions/UIKit 12, others small.
   - To port a file: remove its line, re-run the script, build, then fix or gate.
2. **Core compiles on macOS** (all of `Core/` is included). The changes there:
   - `import UIKit` → `#if canImport(UIKit) import UIKit #else import AppKit #endif` (20 files).
   - BGTaskScheduler paths: the existing `#if !targetEnvironment(simulator)` became `… && !os(macOS)`
     (MangaManager, BackupManager, DownloadQueue). The BGContinuedProcessingTask title updates are gated,
     and `Extensions/BackgroundTasks/BGTaskScheduler.swift` is gated.
   - `Reachability`: `.isWWAN` is unavailable on macOS, so it returns `.wifi`.
   - `Page.toNew()`: wraps NSImage in `AidokuRunner.NSImageFixed` on macOS.
   - `MangaManager.refreshLibrary`: on macOS the refresh-progress UI calls go to the macOS `AppDelegate`
     (the same `showLibraryRefreshView` / `setLibraryRefreshProgress` / `hideAccessoryView` API as the iOS TabBarController).
   - `WebViewViewController`: macOS variant is an `NSViewController` presented as a sheet (Cloudflare captcha popup).
   - `AnkiManager.showNotes` and the YearInReview share-image generation are no-ops on macOS (TODO).
3. **Platform shims (`Aidoku/Core/Utilities/Platform/`, compiled only on macOS):**
   - `UIKitCompat+macOS.swift`: typealiases `PlatformImage/UIImage=NSImage`, `UIColor=NSColor`, `UIFont=NSFont`,
     `UIView=NSView`, `UIViewController=NSViewController`, `UIEdgeInsets=NSEdgeInsets`. It also adds NSImage helpers
     (`pngData`, `jpegData`, `heicData`, `cgImage`, `init(systemName:)`, `init(cgImage:scale:orientation:)`), semantic
     `NSColor` names (`systemBackground`, `secondaryLabel`, `systemGray4`, …), `UIColor(dynamicProvider:)`, `Color(uiColor:)`,
     `Image(uiImage:)`, `UIDevice` (idiom `.mac`), `UIReturnKeyType`/`UIKeyboardType`/`UITextAutocapitalizationType` (UIKit raw values),
     a `UIAlertAction` stand-in, a `UIApplication` stand-in (`shared.appDelegate`, `isIdleTimerDisabled` via ProcessInfo activity,
     `applicationState`, `open(_:)`, notification names), and `NSViewController.present(_:animated:)` / `dismiss(animated:)`.
     - Why: one shim file keeps the shared Core call sites unchanged, instead of scattering `#if`s across 20+ files.
       `PlatformImage` is redefined in the app module because on macOS, `AidokuRunner.PlatformImage` (`NSImageFixed`) and
       `Nuke.PlatformImage` (`NSImage`) differ and would be ambiguous.
   - `SwiftUICompat+macOS.swift`: no-op `navigationBarTitleDisplayMode(_:)` and `listRowSpacing(_:)`.
4. **Gated shared SwiftUI helpers:** `Extensions/SwiftUI/View.swift` (UIKit hosting wrapper, iOS-only modifiers),
   `CloseButton.swift` (UIKit fallback button), `PlatformNavigationStack.swift`.
5. **macOS app entry (`Aidoku/App/macOS/`, whole files under `#if os(macOS)`):**
   - `AidokuMacApp.swift`: the `@main` SwiftUI `App` with `@NSApplicationDelegateAdaptor`. The iOS `@main AppDelegate`
     is excluded on macOS.
   - `MacAppDelegate.swift`: a class named `AppDelegate` (`NSApplicationDelegate`, `ObservableObject`). It provides the API
     surface Core uses: `isSideloaded`, `legacySettingKeys`, `show/update/hideLoadingIndicator`, `presentAlert` (NSAlert),
     `handleSourceMigration`, `visibleViewController`/`topViewController`, `migrateSettings`, and library refresh progress.
     Launch work: `AppSettings.registerDefaults`, Core Data init, iCloud check, Nuke pipeline, `SourceManager.start()`.
   - `MacRootView.swift`: a `NavigationSplitView` sidebar (Library/Browse/History/Search/Settings) with a placeholder detail
     view and a loading overlay. The sidebar collapses on its own in narrow windows.

## Stage 2: usable app (DONE)

### App shell (`Aidoku/App/macOS/`)
- `MacRootView`: `NavigationSplitView` with a sidebar (Library, Browse, History, Search, Settings, Cmd-1…5). Each section has
  its own `NavigationCoordinator`/stack, so switching sections keeps each one's navigation path.
- **Narrow windows:** below 720pt of width the sidebar collapses to `.detailOnly`, and it comes back when the window is
  widened. The toolbar toggle still overrides it. Sidebar width is flexible (150–260), and nothing uses fixed content sizes.
  The main window's minimum is 480×480.
- `MacAppDelegate`:
  - Registers the same `UserDefaults` defaults as iOS (the table is copied, with a "keep in sync" comment).
  - Sets up Nuke the same way as iOS, including the `ImagePipeline.Delegate` that skips decoding for page-processor
    requests.
  - Runs `handleChaptersToBeDeleted`, `SourceManager.start()`, and `scheduleLibraryRefresh()`.
  - Handles deep links by pushing `MangaView` into the active section.
- **Launch deadlock fix:** `AppDelegate.init()` touches `CoreDataManager.shared`. SwiftUI `.task`s can run before
  `applicationDidFinishLaunching`. Without this, SourceManager's background load and the main thread deadlocked inside
  `CoreDataManager`'s `dispatch_once`.
- `NavigationCoordinator` (macOS branch): a `NavigationStack` path of type-erased destinations, plus a sheet.
  `push(view)` and `present(view)` keep the iOS API, so shared SwiftUI screens push and present unchanged.
  `present(NSViewController)` special-cases the `UIAlertController` shim (shown as an NSAlert) and `SFSafariViewController`
  (opens the default browser).

### Library (`Features/Library/macOS/MacLibraryView.swift`)
- SwiftUI view on top of the shared `LibraryViewModel` (unchanged). `MacLibraryStore` mirrors `LibraryViewController`'s
  notification observers.
- Features:
  - Adaptive grid (130–210pt cells, so column count follows window width) or a list.
  - Category picker, sort and filters, and search.
  - Unread and download badges.
  - Context menu: details, continue reading, categories, remove.
  - Refresh (Cmd-R) with progress.
- Selecting an item respects the "open reader directly" setting. Continue Reading uses `MangaManager.getNextChapter`.

### Manga detail + chapter list (shared `Features/Manga/*`, un-excluded)
- `MangaView`, the details header, cover page, and chapter cells compile for macOS with small gates:
  - Covers page with a paging `ScrollView` in place of `TabView(.page)`.
  - Image picking uses `.fileImporter`, and saving uses `NSSavePanel`.
  - Category editing uses `MacCategorySelectView`.
  - Sharing uses `NSSharingServicePicker` via `PlatformShare`.
  - Refresh is a `RefreshController` action.
- Author and tag lists use `MacMangaListView`/`MacMangaGrid`, a paged adaptive grid that Browse will reuse.
- Chapter taps open the reader (see below) in place of iOS's `fullScreenCover`.
- Still TODO: trackers (TrackerListView and related views are UIKit) and the migrate flow.

### Reader (`Features/Reader/macOS/`): iOS Texture reader untouched
- `MacReaderModel`:
  - Loads pages through the shared `ReaderPagedViewModel` (source page list or downloaded pages, with next-chapter
    preloading).
  - Resolves the reading mode exactly as `ReaderViewController.setReadingMode` does (per-series key, then global default,
    then `manga.viewer`, then the stored source mode, then rtl).
  - Ports the iOS next/previous chapter logic, including duplicate and scanlator matching.
  - Writes history and progress the same way: `setProgress`, `addHistory` on the last page, reading sessions, incognito,
    and delete-after-reading with the same persisted `Data.chaptersToBeDeleted` key.
- `MacPageLoader`: a port of `ReaderPageView.setPage` without UIKit.
  - Handles embedded images, archive entries (via `ReaderTemporaryPageStore`), URLs, base64, and text pages.
  - URL pages use the source's modified request plus the same processors: page interceptor (with
    `processWithoutImage` fallback), crop borders, downsample/upscale.
  - Keeps an in-memory cache bounded around the current page, and prefetches `Reader.pagesToPreload` pages.
- `MacReaderView`:
  - **Paged** (rtl/ltr/vertical): single page, or a two-page spread when the window is landscape-shaped
    (`Reader.pagedPageLayout` = auto, width > 1.1 × height) or set to double. The first page stays alone, and wide or text
    pages are never paired. RTL spreads and the slider run right to left. Clicking the left or right third of the page
    turns it; the middle toggles controls. Pinch zoom, and double-click zoom.
  - **Strip** (webtoon/continuous): a lazy vertical scroll fitted to width. Honours `Reader.pillarbox`. The mac-only
    toggle "Limit Strip Width" (on by default) caps the column at 0.8 × window height, so wide windows don't produce
    unreadably tall pages.
  - Both modes have chapter transition pages, a page slider, a chapter-list popover, a reading-mode and page-layout menu,
    and background colour from `Reader.backgroundColor`.
  - **Keys:** arrows, Space/Shift-Space, PageUp/Down, Home/End, `[` and `]` for chapters, Tab for controls, F for full
    screen, Esc to leave full screen or close.
- **Windows:** the reader opens in its own window (`WindowGroup(id: "reader", for: UUID.self)`), like Books. There is one
  window per series; reopening a series reuses its window. Windows aren't restored at relaunch.
  `AppDelegate.openReader(...)` keeps the iOS call shape. `MacRootView` turns it into `openWindow`.
- **Immersive mode:** the native `NSWindow` full-screen toggle (toolbar button or F). The window toolbar hides with the
  controls when windowed, and auto-hides in full screen.
- Not ported yet: text-novel pagination and themes, live text and dictionary lookup, auto-scroll, page description
  button, tap-zone presets, the reader settings sheet (the iOS `ReaderSettingsView` is UIKit-bound; reader `UserDefaults`
  keys are shared, so values set elsewhere apply), and trackpad swipe paging.

### Browse/Source + Search
- **Browse** (`Features/Browse/macOS/MacBrowseView.swift`): built on the shared `BrowseViewModel`.
  - Shows sections for Updates (with an update button), Pinned (reorderable) and Installed.
  - Search; a context menu with pin, enable/disable and uninstall (the local source asks before deleting files);
    refresh of source lists.
  - The shared `AddSourceView` opens as a sheet. Its search uses `.searchable` and its `.aix` import uses `.fileImporter`
    in place of `customSearchable`/`DocumentPickerView`.
  - Listens to the same `.updateSourceList(s)` notifications as iOS.
- **Source** (`Features/Source/macOS/MacSourceView.swift`): the macOS replacement for `NewSourceViewController`.
  - Browsing uses the shared `ListingsHeaderView` + `SourceHomeContentView`. A macOS init passes in the section's
    `NavigationCoordinator` in place of a UIKit holding controller.
  - Search and filters use `SearchFilterHeaderView`, the `FilterListSheetView` sheet, and `SourceSearchViewModel`
    results in the adaptive `MacMangaGrid`. Enabled filters persist under the iOS key.
  - A toolbar filter toggle switches to search mode; the More menu has Settings (`SourceSettingsView` in a sheet stack)
    and Open Website.
- **Search** (`Features/Search/macOS/MacSearchView.swift`): hosts the shared `SearchContentView`.
  - Uses the same content-rating/language/source `FilterHeaderView` filters, persisted under `Search.filters`.
  - Opening a result pushes the search-only `MacSourceView`.
  - "Search for title" from manga details (`appDelegate.search(for:)`) switches to this section with the query.
- **Shared home components** (`Features/Source/Home/*`) compile on macOS. Replacements:
  - `CollectionView.mangaListLayout` is replaced by `MacPagedColumnsView`, with the same 100pt rows, columns per
    ~340pt and group paging.
  - `Carousel` is replaced by a SwiftUI paging carousel (`MacCarousel.swift`) that auto-scrolls and pauses on hover.
  - `HomeGridView` sizes columns from the container width; on macOS, "landscape" means the window is wider than tall.
- `UIKitScreenShims+macOS.swift`: SwiftUI stand-ins named `MangaViewController`, `SourceListingViewController` and
  `OldMangaCollectionViewController` (grid metrics only), so shared code that does `path.push(MangaViewController(...))`
  compiles unchanged.
- **Settings plumbing un-excluded:**
  - `SettingView` and `WebView` (`NSViewRepresentable` on macOS).
  - `LoginShimViewController` (an AppKit `ASWebAuthenticationSession` anchor).
  - `OIDCLoginView` (a `WKWebView` `NSViewRepresentable`).
  - Link settings open in the default browser.
  - Alerts with text fields use a `UITextField` wrapper. `isSecureTextEntry` swaps in an `NSSecureTextField`, and
    `textFieldDisablesLastActionWhenEmpty` is honoured.
- `FilterHeaderView` on macOS uses plain buttons and button-style menus with hidden indicators; AppKit pop-up chrome
  clashed with the chip styling.
- No-op `keyboardType` and `textInputAutocapitalization` overloads on macOS.
- Not ported yet: local file import (`LocalFileImportView`) and the legacy `SourceViewController`. Legacy sources open in `MacSourceView`, which works through the runner abstraction.

### Snapshot harness (DEBUG only: `App/macOS/MacSnapshotHarness.swift`)
```sh
APP=dd-mac/Build/Products/Debug/Aidoku.app/Contents/MacOS/Aidoku
$APP -snapshotDir /tmp/snap [-snapshotSection library|browse|search|history|settings]  # main window: 3 sizes
$APP -snapshotDir /tmp/snap -snapshotSection settings -snapshotClick 400,138  # + a shot after clicking (x,y from top-left)
$APP -snapshotDir /tmp/snap -snapshotReader                         # reader with generated pages: paged + strip at 3 sizes
$APP -snapshotDir /tmp/snap -snapshotManga                          # manga detail + chapter list (canned series) at 3 sizes
```
- Renders with `cacheDisplay`, so no Screen Recording permission is needed. Each shot logs the requested and actual size,
  then the app quits.
- It renders into its own `NSPanel`, because tiling window managers (e.g. AeroSpace) pin normal windows to tile sizes.
- Reader mode uses DEBUG hooks on `MacReaderModel`: canned pages, a fixed mode, and history writes disabled. It never
  touches the library or history. It also checks that `openReader` opens a separate window and that closing it frees the
  session.
- Materials and glass don't render through `cacheDisplay`, so controls on top of content keep a solid scrim.

### Layout pass (macOS window shapes)
Every screen below was checked with the harness at landscape (1280×800), portrait (520×900) and narrow (480×640, or
380×640 for the reader):

| Screen | How it adapts |
|---|---|
| Root | The sidebar collapses below 720pt and returns when widened. |
| Library | Grid columns follow the window width. |
| Browse, Search | Empty states and the filter bar fit every width. |
| Manga detail | The title wraps, tags scroll, and chapter titles truncate. |
| Reader | Paged mode switches between single page and spread based on window shape. Strip width follows the window. |

- No fixed content widths remain in macOS code.
- Sheet minimums are capped under the 480pt main-window minimum, so sheets never spill past a narrow window. Larger
  sizes stay as ideal sizes.
- Fix: chapter rows (and other shared `Button` rows) use `.buttonStyle(.plain)` on macOS. The default bordered bezel
  made each row a grey card.

### History + Settings (shared views, un-excluded)
- The sidebar's History and Settings sections now host the shared `HistoryView` and `SettingsView` in the section's
  `CoordinatedNavigationStack`. History opens manga detail and the reader window, the same as Library.
- Settings rows: `SettingView` applies `.buttonStyle(.plain)` on macOS, and its `NavigationLink(isActive:)` rows go
  through `settingLink(destination:label:)`. On macOS that helper pushes via the `macNavigationCoordinator`
  environment value, because the value-based `NavigationStack` ignores `isActive` links. Search-result pages push
  through `path.push(_:title:)` instead of a `UIHostingController`.
- Works natively:
  - Source lists (add/remove)
  - Downloads (downloaded manga, chapter export)
  - Tracking (login via `ASWebAuthenticationSession`, anchored by `LoginShimViewController`)
  - Categories, Backups (create/restore/export), Insights, Dictionaries (list + import), Updates, Download Queue
    (Library toolbar), Migration
- Appearance setting: applied through `NSApp.appearance` (`App/macOS/MacAppearance.swift`), at launch and on change.
- Logs: "Display Logs" pushes `Features/Settings/macOS/MacLogView.swift`, a SwiftUI live log viewer with copy and
  clear. "Export Logs" uses `PlatformShare`.
- `Core/Utilities/Platform/SwiftUIWrappers+macOS.swift`: same-named stand-ins for the iOS wrappers.
  - `SafariView` opens the URL in the default browser, then dismisses.
  - `DocumentPickerView` runs an `NSOpenPanel`, then dismisses.
- Shims added:
  - `NSColor.resolvedColor(with:)` and `NSImage.withTintColor(_:renderingMode:)`
  - `ListStyle.grouped`/`.insetGrouped` mapped to `.inset`
  - `customSearchable(...)` mapped to `.searchable`
  - `onReportScrollVisibilityChange`
- Tracking from manga detail:
  - The tracker button presents `TrackerListView` in a sheet. The iOS `TrackerModalViewController` only hosts this
    view.
  - The progress counter uses a popover with a field and stepper instead of the `UIPickerView` coordinator.
  - The chapter offset is set through a text-field alert.
- Migration: the manga "Migrate" action uses `NavigationCoordinator.presentStack(_:)`. This is a sheet with its own
  stack, so pushes stay inside it, and `dismiss()` closes the whole sheet, matching how iOS dismisses a presented
  navigation controller.
- Source deep links open listings as well as manga.
- Downloads and Downloaded Manga have no iOS editing-toolbar chrome on macOS (it's a no-op there). Their SwiftUI
  toolbar items still work.

## Final feature matrix (macOS native build)

### Fully native on macOS
| Area | Implementation |
|---|---|
| App shell | `NavigationSplitView` sidebar (Library/Browse/Search/History/Settings). Collapses when narrow. Menus and commands. |
| Library | `MacLibraryView`: grid/list, categories, sort/filter, refresh, Updates, Download Queue |
| Manga detail + chapters | Shared `MangaView` (SwiftUI). Category sheet, tracker sheet, migrate sheet, share. |
| Reader | `Features/Reader/macOS`: paged (single/spread) and vertical strip, text pages. Separate window, `NSWindow` fullscreen. |
| Browse / sources | `MacBrowseView`, `MacSourceView` (home, listings, filters, source settings), source install/lists |
| Search | `MacSearchView`: global search across sources |
| History | Shared `HistoryView` |
| Settings | Shared `SettingsView` and all setting pages (appearance, library, reader, dictionaries, tracking, iCloud sync, advanced, about) |
| Source lists, Downloads, Backups, Categories, Insights | Shared SwiftUI views |
| Trackers | Login sheets (`ASWebAuthenticationSession`), tracker list/search/settings |
| Updates, Download queue, Migration | Shared SwiftUI views |
| Logs | `MacLogView` (SwiftUI) |

### Gated out on macOS (iOS-only code paths, excluded via `macos-excluded.txt` or `#if`)
| Gated out | Why / macOS replacement |
|---|---|
| UIKit tab/navigation shell (`TabBarController`, `NavigationController`, `SceneDelegate`, `AppDelegate`) | Replaced by `App/macOS` (SwiftUI `App`, `MacAppDelegate`) |
| UIKit view controllers (Library/Browse/Search/Manga/Source/MangaList/SourceListing) | Replaced by SwiftUI macOS views or same-named SwiftUI stand-ins |
| Texture reader (`Readers/Paged`, `Webtoon`, `Text/*`, `Page`, `Toolbar`) and `App/Common/AsyncDisplayKit` | Native SwiftUI reader |
| Legacy source UI (`Features/Source/Legacy/*`) | Legacy sources run through the runner in `MacSourceView` |
| Year in Review (`Features/Settings/YearInReview/**`, Settings/Insights entry points) | TODO: UIKit vertical pager and share-image renderer |
| Reader dictionary overlay/popup (`Features/Dictionary/Overlay`, `Popup`, `ReaderDictionaryCoordinator`) | TODO: needs text selection in the SwiftUI reader |
| Anki vocab details (`DictionaryVocabDetailsView`) | TODO: `UITextView`/`UIMenu` screen; the vocab list works but rows don't open details |
| Local file import (`LocalFileImportView`) | TODO: document-picker and UIKit flow |
| `TrackerModalViewController`, `TrackerSettingOptionViewCoordinator` | Replaced by a sheet and a popover |
| `LogViewController` | Replaced by `MacLogView` |
| `ImagePicker`, `InterfaceOrientationsViewModifier`, `IncognitoBannerView` | Not applicable. There are no orientations. Incognito is a setting toggle. |
| Background tasks (BGTaskScheduler), auto-backup scheduling | TODO: `NSBackgroundActivityScheduler`. Library refreshes on launch. |

### Remaining TODO(macOS-port) (`grep -rn "TODO(macOS-port)" Aidoku`)
1. Year in Review: port the pager and share images (`YearInReviewManager`, `SettingsView`, `InsightsView`).
2. Anki vocab details on macOS (`DictionaryVocabListView`, `AnkiManager`).
3. Source id-migration flow: extract `AppDelegate.handleSourceMigration` into a shared helper (`MacAppDelegate`).
   It currently only alerts.
4. `migrateSettings()` body from the iOS `AppDelegate` (`MacAppDelegate`).
5. Background refresh and auto-backup via `NSBackgroundActivityScheduler` (`MacAppDelegate`, `BackupManager`).
6. Review the minimal UIKit/SwiftUI shims (`UIKitCompat+macOS`, `SwiftUICompat+macOS`). Replace call sites with
   native APIs where it helps, e.g. `fullScreenCover` → sheet.
7. Not tagged but open:
   - Reader dictionary lookup
   - Local file import
   - Reachability Wi-Fi-only download observer and the notifications delegate
   - Texture/Gifu replacements for animated covers
   - `NSColor` gray approximations

## Commands
```sh
# native macOS
xcodebuild -scheme Aidoku -destination 'platform=macOS' -derivedDataPath ./dd-mac \
  -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO build
# iOS regression
xcodebuild -scheme Aidoku -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath ./dd-ios \
  -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO build
# after editing macos-excluded.txt
python3 scripts/sync-macos-exclusions.py
```
