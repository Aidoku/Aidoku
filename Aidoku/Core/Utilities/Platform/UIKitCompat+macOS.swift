//
//  UIKitCompat+macOS.swift
//  Aidoku (macOS)
//
//  Thin compile-time shims that map the handful of UIKit names used by shared
//  (Core) code onto their AppKit equivalents, so that code compiles unchanged
//  on native macOS. This file is empty on iOS / Mac Catalyst.
//
//  TODO(macOS-port): these are deliberately minimal. Prefer replacing call sites
//  with cross-platform SwiftUI/Foundation APIs over growing this file.
//

#if os(macOS)
import AppKit
import SwiftUI

// MARK: - Type aliases

/// Shadows both `AidokuRunner.PlatformImage` (`NSImageFixed`) and `Nuke.PlatformImage`
/// (`NSImage`) inside the app module so existing code keeps treating it as an image class.
typealias PlatformImage = NSImage
typealias UIImage = NSImage
typealias UIColor = NSColor
typealias UIFont = NSFont
typealias UIView = NSView
typealias UIViewController = NSViewController
typealias UIEdgeInsets = NSEdgeInsets

// MARK: - NSImage

extension NSImage {
    /// Mirrors `AidokuRunner`'s `UIImage.image` shim.
    var image: NSImage { self }

    convenience init(cgImage: CGImage) {
        self.init(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    convenience init(cgImage: CGImage, scale: CGFloat, orientation: UIImage.Orientation) {
        let scale = scale > 0 ? scale : 1
        self.init(
            cgImage: cgImage,
            size: NSSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
        )
    }

    enum Orientation: Int, Sendable {
        case up, down, left, right, upMirrored, downMirrored, leftMirrored, rightMirrored
    }

    /// AppKit images carry no orientation; always `.up`.
    var imageOrientation: Orientation { .up }

    var scale: CGFloat {
        guard let rep = representations.first, rep.pixelsWide > 0, size.width > 0 else { return 1 }
        return CGFloat(rep.pixelsWide) / size.width
    }

    var cgImage: CGImage? {
        var rect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    convenience init?(systemName: String) {
        self.init(systemSymbolName: systemName, accessibilityDescription: nil)
    }

    func heicData() -> Data? {
        guard let cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.heic" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private func bitmapRep() -> NSBitmapImageRep? {
        if let cgImage {
            return NSBitmapImageRep(cgImage: cgImage)
        }
        guard let tiff = tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)
    }

    func pngData() -> Data? {
        bitmapRep()?.representation(using: .png, properties: [:])
    }

    func jpegData(compressionQuality: CGFloat) -> Data? {
        bitmapRep()?.representation(using: .jpeg, properties: [.compressionFactor: compressionQuality])
    }
}

// MARK: - NSColor semantic colors

extension NSColor {
    static var systemBackground: NSColor { .windowBackgroundColor }
    static var secondarySystemBackground: NSColor { .controlBackgroundColor }
    static var tertiarySystemBackground: NSColor { .textBackgroundColor }
    static var systemGroupedBackground: NSColor { .windowBackgroundColor }
    static var secondarySystemGroupedBackground: NSColor { .controlBackgroundColor }
    static var tertiarySystemGroupedBackground: NSColor { .textBackgroundColor }
    static var label: NSColor { .labelColor }
    static var secondaryLabel: NSColor { .secondaryLabelColor }
    static var tertiaryLabel: NSColor { .tertiaryLabelColor }
    static var quaternaryLabel: NSColor { .quaternaryLabelColor }
    static var placeholderText: NSColor { .placeholderTextColor }
    static var separator: NSColor { .separatorColor }
    static var opaqueSeparator: NSColor { .gridColor }
    static var link: NSColor { .linkColor }
    static var tintColor: NSColor { .controlAccentColor }
    static var systemFill: NSColor { .systemGray.withAlphaComponent(0.2) }
    static var secondarySystemFill: NSColor { .systemGray.withAlphaComponent(0.16) }
    static var tertiarySystemFill: NSColor { .systemGray.withAlphaComponent(0.12) }
    static var quaternarySystemFill: NSColor { .systemGray.withAlphaComponent(0.08) }
    static var systemGray2: NSColor { .systemGray.withAlphaComponent(0.85) }
    static var systemGray3: NSColor { .systemGray.withAlphaComponent(0.7) }
    static var systemGray4: NSColor { .systemGray.withAlphaComponent(0.55) }
    static var systemGray5: NSColor { .systemGray.withAlphaComponent(0.35) }
    static var systemGray6: NSColor { .systemGray.withAlphaComponent(0.2) }
}

// MARK: - Dynamic colors

enum UIUserInterfaceStyle: Int, Sendable {
    case unspecified, light, dark
}

/// Only the trait that shared code reads inside `UIColor(dynamicProvider:)`.
struct UITraitCollection: Sendable {
    let userInterfaceStyle: UIUserInterfaceStyle
}

extension NSColor {
    /// Resolves a dynamic color for a light/dark style, like UIColor.resolvedColor(with:).
    func resolvedColor(with traits: UITraitCollection) -> NSColor {
        let appearance = NSAppearance(named: traits.userInterfaceStyle == .dark ? .darkAqua : .aqua) ?? .currentDrawing()
        var resolved = self
        appearance.performAsCurrentDrawingAppearance {
            resolved = self.usingColorSpace(.deviceRGB) ?? self
        }
        return resolved
    }

    convenience init(dynamicProvider: @escaping @Sendable (UITraitCollection) -> NSColor) {
        self.init(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return dynamicProvider(UITraitCollection(userInterfaceStyle: isDark ? .dark : .light))
        }
    }
}

// MARK: - SwiftUI bridging initializers

extension Color {
    init(uiColor: NSColor) {
        self.init(nsColor: uiColor)
    }
}

extension Image {
    init(uiImage: NSImage) {
        self.init(nsImage: uiImage)
    }
}

// MARK: - UIDevice

enum UIUserInterfaceIdiom: Int, Sendable {
    case unspecified = -1
    case phone, pad, tv, carPlay, mac, vision
}

@MainActor
final class UIDevice {
    static let current = UIDevice()

    nonisolated var userInterfaceIdiom: UIUserInterfaceIdiom { .mac }
    var systemVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }
    var model: String { "Mac" }
}

// MARK: - UIScreen

@MainActor
final class UIScreen {
    static let main = UIScreen()

    nonisolated var scale: CGFloat {
        MainActor.assumeIsolated { NSScreen.main?.backingScaleFactor } ?? 2
    }

    var bounds: CGRect {
        NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
}

// MARK: - Image tinting

extension NSImage {
    enum RenderingMode: Sendable {
        case automatic, alwaysOriginal, alwaysTemplate
    }

    /// UIKit-style tinted copy of a (symbol) image.
    func withTintColor(_ color: NSColor, renderingMode: RenderingMode = .automatic) -> NSImage {
        let tinted = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.isTemplate = renderingMode == .alwaysTemplate
        return tinted
    }
}

// MARK: - Text input traits

// Raw values match UIKit so settings serialized on iOS decode identically.
enum UIReturnKeyType: Int, Sendable {
    case `default`, go, google, join, next, route, search, send, yahoo, done, emergencyCall, `continue`
}

enum UIKeyboardType: Int, Sendable {
    case `default`, asciiCapable, numbersAndPunctuation, URL, numberPad, phonePad, namePhonePad
    case emailAddress, decimalPad, twitter, webSearch, asciiCapableNumberPad
}

enum UITextAutocapitalizationType: Int, Sendable {
    case none, words, sentences, allCharacters
}

enum UITextAutocorrectionType: Int, Sendable {
    case `default`, no, yes
}

/// Stand-in for `UITextField` in alerts: wraps an `NSTextField`, swapping in an
/// `NSSecureTextField` when `isSecureTextEntry` is set (AppKit can't toggle that in place).
final class UITextField: NSView {
    private(set) var field: NSTextField

    override init(frame frameRect: NSRect) {
        field = NSTextField(frame: NSRect(origin: .zero, size: frameRect.size))
        super.init(frame: frameRect)
        install(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func install(_ newField: NSTextField) {
        field.removeFromSuperview()
        newField.frame = bounds
        newField.autoresizingMask = [.width, .height]
        addSubview(newField)
        field = newField
    }

    var placeholder: String? {
        get { field.placeholderString }
        set { field.placeholderString = newValue }
    }

    var text: String? {
        get { field.stringValue }
        set { field.stringValue = newValue ?? "" }
    }

    var isSecureTextEntry: Bool {
        get { field is NSSecureTextField }
        set {
            guard newValue != isSecureTextEntry else { return }
            let replacement = newValue ? NSSecureTextField() : NSTextField()
            replacement.placeholderString = field.placeholderString
            replacement.stringValue = field.stringValue
            replacement.contentType = field.contentType
            install(replacement)
        }
    }

    var textContentType: NSTextContentType? {
        get { field.contentType }
        set { field.contentType = newValue }
    }

    var autocorrectionType: UITextAutocorrectionType {
        get { field.isAutomaticTextCompletionEnabled ? .default : .no }
        set { field.isAutomaticTextCompletionEnabled = newValue != .no }
    }

    // keyboard traits have no meaning for a Mac text field
    var returnKeyType: UIReturnKeyType = .default
    var keyboardType: UIKeyboardType = .default
    var autocapitalizationType: UITextAutocapitalizationType = .none
}

extension NSTextContentType {
    /// UIKit spelling; AppKit has no dedicated e-mail content type.
    static var emailAddress: NSTextContentType { .username }
}

// MARK: - UIAlertAction

/// Minimal stand-in for `UIAlertAction`, rendered with `NSAlert` by the macOS `AppDelegate`.
final class UIAlertAction {
    enum Style: Int, Sendable {
        case `default`, cancel, destructive
    }

    let title: String?
    let style: Style
    let handler: ((UIAlertAction) -> Void)?
    var isEnabled = true

    init(title: String?, style: Style, handler: ((UIAlertAction) -> Void)? = nil) {
        self.title = title
        self.style = style
        self.handler = handler
    }
}

// MARK: - UIAlertController

/// Minimal stand-in for `UIAlertController`. Presenting it (via `present(_:animated:)`)
/// shows an `NSAlert`; text fields become an accessory stack of `UITextField` wrappers.
final class UIAlertController: NSViewController {
    enum Style: Int, Sendable {
        case actionSheet, alert
    }

    var message: String?
    let preferredStyle: Style
    private(set) var actions: [UIAlertAction] = []
    private(set) var textFields: [UITextField]?
    var preferredAction: UIAlertAction?
    /// Mirrors iOS `textFieldDisablesLastActionWhenEmpty`: the last non-cancel button is
    /// enabled only while the first text field has text.
    var lastActionRequiresText = false
    private var textObserver: NSObjectProtocol?

    init(title: String?, message: String?, preferredStyle: Style) {
        self.message = message
        self.preferredStyle = preferredStyle
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView()
    }

    func addAction(_ action: UIAlertAction) {
        actions.append(action)
    }

    func addTextField(configurationHandler: ((UITextField) -> Void)? = nil) {
        let field = UITextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        configurationHandler?(field)
        textFields = (textFields ?? []) + [field]
    }

    /// Runs the alert as a sheet on the key window (or app-modal if there is none).
    func show(completion: (() -> Void)? = nil) {
        let alert = NSAlert()
        alert.messageText = title ?? ""
        alert.informativeText = message ?? ""

        let actions = actions.isEmpty
            ? [UIAlertAction(title: NSLocalizedString("OK"), style: .cancel)]
            : actions
        let ordered = actions.filter { $0.style != .cancel } + actions.filter { $0.style == .cancel }
        for action in ordered {
            let button = alert.addButton(withTitle: action.title ?? "")
            button.isEnabled = action.isEnabled
            button.hasDestructiveAction = action.style == .destructive
            if action.style == .cancel {
                button.keyEquivalent = "\u{1b}"
            }
        }

        if let textFields, !textFields.isEmpty {
            let stack = NSStackView(views: textFields)
            stack.orientation = .vertical
            stack.frame = NSRect(x: 0, y: 0, width: 260, height: CGFloat(textFields.count) * 30)
            alert.accessoryView = stack
            alert.window.initialFirstResponder = textFields.first?.field

            if lastActionRequiresText, let field = textFields.first?.field,
               let index = ordered.lastIndex(where: { $0.style != .cancel }) {
                let button = alert.buttons[index]
                button.isEnabled = !field.stringValue.isEmpty
                textObserver = NotificationCenter.default.addObserver(
                    forName: NSControl.textDidChangeNotification,
                    object: field,
                    queue: .main
                ) { [weak button, weak field] _ in
                    MainActor.assumeIsolated {
                        button?.isEnabled = !(field?.stringValue.isEmpty ?? true)
                    }
                }
            }
        }

        let handle: (NSApplication.ModalResponse) -> Void = { response in
            if let observer = self.textObserver {
                NotificationCenter.default.removeObserver(observer)
                self.textObserver = nil
            }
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

// MARK: - UIApplication

/// Minimal stand-in for `UIApplication`, covering what shared code touches.
@MainActor
final class UIApplication {
    static let shared = UIApplication()

    enum State: Int, Sendable {
        case active, inactive, background
    }

    nonisolated static let significantTimeChangeNotification = NSNotification.Name.NSSystemClockDidChange
    nonisolated static let willEnterForegroundNotification = NSApplication.willBecomeActiveNotification
    nonisolated static let didEnterBackgroundNotification = NSApplication.didResignActiveNotification
    nonisolated static let didBecomeActiveNotification = NSApplication.didBecomeActiveNotification
    nonisolated static let willResignActiveNotification = NSApplication.willResignActiveNotification
    nonisolated static let willTerminateNotification = NSApplication.willTerminateNotification
    nonisolated static let openSettingsURLString = "x-apple.systempreferences:"

    var appDelegate: AppDelegate? {
        NSApp.delegate as? AppDelegate ?? AppDelegate.shared
    }

    var applicationState: State {
        NSApp.isActive ? .active : .background
    }

    private var idleActivity: NSObjectProtocol?

    /// Maps to a `ProcessInfo` activity that prevents idle sleep.
    var isIdleTimerDisabled: Bool {
        get { idleActivity != nil }
        set {
            if newValue, idleActivity == nil {
                idleActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleDisplaySleepDisabled, .userInitiated],
                    reason: "Aidoku long-running task"
                )
            } else if !newValue, let activity = idleActivity {
                ProcessInfo.processInfo.endActivity(activity)
                idleActivity = nil
            }
        }
    }

    func open(_ url: URL, options: [String: Any] = [:], completionHandler: ((Bool) -> Void)? = nil) {
        let result = NSWorkspace.shared.open(url)
        completionHandler?(result)
    }

    func canOpenURL(_ url: URL) -> Bool {
        NSWorkspace.shared.urlForApplication(toOpen: url) != nil
    }
}

// MARK: - UIPasteboard

@MainActor
final class UIPasteboard {
    static let general = UIPasteboard()

    var string: String? {
        get { NSPasteboard.general.string(forType: .string) }
        set {
            NSPasteboard.general.clearContents()
            if let newValue {
                NSPasteboard.general.setString(newValue, forType: .string)
            }
        }
    }

    var image: NSImage? {
        get { NSImage(pasteboard: NSPasteboard.general) }
        set {
            NSPasteboard.general.clearContents()
            if let newValue {
                NSPasteboard.general.writeObjects([newValue])
            }
        }
    }

    var url: URL? {
        get { NSURL(from: NSPasteboard.general) as URL? }
        set {
            NSPasteboard.general.clearContents()
            if let newValue {
                NSPasteboard.general.writeObjects([newValue as NSURL])
            }
        }
    }
}

// MARK: - SFSafariViewController

/// On macOS web links open in the user's default browser instead of an in-app Safari sheet.
/// Presenting this controller (via `present(_:animated:)`) just opens `url`.
final class SFSafariViewController: NSViewController {
    let url: URL

    init(url: URL) {
        self.url = url
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView()
    }
}

// MARK: - NSViewController presentation compat

extension NSViewController {
    func present(_ viewController: NSViewController, animated: Bool, completion: (() -> Void)? = nil) {
        if let safari = viewController as? SFSafariViewController {
            NSWorkspace.shared.open(safari.url)
        } else if let alert = viewController as? UIAlertController {
            alert.show(completion: completion)
            return
        } else {
            presentAsSheet(viewController)
        }
        completion?()
    }

    func dismiss(animated: Bool, completion: (() -> Void)? = nil) {
        if let presentingViewController {
            presentingViewController.dismiss(self)
        } else {
            view.window?.close()
        }
        completion?()
    }
}
#endif
