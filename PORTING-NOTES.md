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

## Known gaps / TODO(macOS-port) (grep the tag)
- **All feature screens are placeholders on macOS.** Next stage: port Library, Browse, Manga detail, and Reader to SwiftUI
  views that compile on both platforms, shrinking `macos-excluded.txt`.
- The macOS `AppDelegate` doesn't yet copy the iOS `UserDefaults.register(defaults:)` table (Reader.* defaults),
  `performMigration`, `handleChaptersToBeDeleted`, the Reachability Wi-Fi-only download observer, notifications delegate,
  `scheduleLibraryRefresh`/`scheduleAutoBackup`, or deep-link (`aidoku://`) handling. The fix is to extract these from the iOS
  AppDelegate into a shared, platform-neutral launch helper (iOS behavior unchanged).
- Background refresh / auto-backup / background downloads: BGTaskScheduler is unavailable on macOS.
  Use `NSBackgroundActivityScheduler`.
- `ImagePipeline.Delegate` (`imageDecoder(for:)`, which skips decoding for page-processor requests) is not set on macOS yet.
  It matters once the reader is ported.
- Texture- and Gifu-based views (animated GIF covers, list/grid nodes) need SwiftUI/Nuke replacements.
- Year-in-Review share images, Anki vocab details, and the source id-migration flow are stubbed on macOS.
- Orientation: `InterfaceOrientationCoordinator` and the reader orientation lock live in excluded files. On macOS they should
  become window-size-driven layouts plus an NSWindow fullscreen toggle for immersive reading.
- `NSColor` grays are approximations (alpha-blended `systemGray`).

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
