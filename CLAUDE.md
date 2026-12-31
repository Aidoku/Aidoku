# Project: Aidoku (macOS-native port)

Fork of Aidoku/Aidoku (upstream `remote: origin` points at thinktank01/Aidoku; add `upstream` = Aidoku/Aidoku).
Goal: make Aidoku a **native macOS app** (macosx SDK, NOT Mac Catalyst, NOT "Designed for iPad"), fully usable in **both landscape and portrait** window sizes (resizable window, sidebar collapses gracefully).

## Ground rules
- Do NOT enable Mac Catalyst (`SUPPORTS_MACCATALYST` must stay off). The deliverable builds with `-destination 'platform=macOS'`.
- Keep the iOS target fully intact — every change must be additive via `#if os(macOS)` / `#if !os(iOS)` compile gates or platform-specific files. iOS behavior must not regress.
- Prefer SwiftUI-native solutions over AppKit bridges. Use AppKit (`NSApplication`, `NSWindow`) only where SwiftUI can't express it (window style, menus, fullscreen/tilt behaviors).
- UIKit shims: where a UIKit type has no macOS equivalent (UIInterfaceOrientationManager, UIApplication.shared.openURL, etc.), add thin `#if os(macOS)` wrappers in `Aidoku/Core/Utilities/Platform/` rather than scattering #ifs, unless a one-line gate is clearly simpler.
- Texture (AsyncDisplayKit) is iOS-only: if any referenced code path needs it on macOS, gate that path out or replace with SwiftUI/Nuke equivalents.
- SwiftLint runs as a build plugin: keep style (4-space indent, existing conventions). Build with `-skipPackagePluginValidation -skipMacroValidation`.

## Orientation / layout requirements
- macOS has no interface orientations: the app must simply be correct at any window aspect ratio. Test mentally and in code paths for narrow-window (portrait-like, sidebar collapsed) and wide (landscape-like, sidebar + content) layouts.
- Any code that locks/queries orientation (`InterfaceOrientationsViewModifier`, reader immersive mode) must no-op sensibly on macOS and instead use window/size-class-driven adaptivity (e.g. `horizontalSizeClass` doesn't exist on macOS — use view geometry / `NavigationSplitView` column behavior).
- Reader: immersive/fullscreen on macOS should use `NSWindow` toggle (hide toolbars), works both window shapes.

## Build commands
- Native macOS: `xcodebuild -scheme Aidoku -destination 'platform=macOS' -derivedDataPath ./dd-mac -skipPackagePluginValidation -skipMacroValidation build`
- iOS sim (regression check): `xcodebuild -scheme Aidoku -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath ./dd-ios -skipPackagePluginValidation -skipMacroValidation build`
- Baseline logs land in /tmp/aidoku-mac-native-build.log

## Status log (keep updated as you work)
- See task notes from the orchestrator for current baseline.
- 2026-12-31 Stage 1 DONE: native macOS build succeeds (product at dd-mac/Build/Products/Debug/Aidoku.app; macOS has no
  "-macosx" suffix), iOS simulator build still succeeds. UIKit-only UI files are excluded on macOS via
  macos-excluded.txt + scripts/sync-macos-exclusions.py; macOS shell lives in Aidoku/App/macOS/. Details: PORTING-NOTES.md.
- 2026-12-31 Stage 2: Library, Manga detail + chapter list, and a native SwiftUI reader (paged + strip, own window,
  NSWindow fullscreen) done; macOS + iOS sim builds green. DEBUG snapshot harness: `-snapshotDir <dir> [-snapshotReader]`.
  Browse/Source + Search done too (Stage 2 steps 1-4). Remaining placeholders: History, Settings sections.
- 2026-12-31 History + Settings ported (source lists, downloads, trackers incl. login, backups, categories,
  insights, logs, updates, download queue, migration); both builds green. Final feature matrix + remaining
  TODO(macOS-port) list: PORTING-NOTES.md "Final feature matrix".
