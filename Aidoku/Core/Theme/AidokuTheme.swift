//
//  AidokuTheme.swift
//  Aidoku
//

import SwiftUI
import UIKit

extension Notification.Name {
    /// Posted when the appearance settings change and views should restyle themselves.
    static let aidokuThemeDidChange = Notification.Name("Aidoku.themeDidChange")
}

// MARK: - Presets

/// Ready-made looks for the app. Every preset carries its own canvas, surface and accent color.
enum ThemePreset: String, CaseIterable, Identifiable {
    case mangaBee
    case mangaDex
    case mangaFire
    case graphite
    case sepia
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
            case .mangaBee: return "Aidoku"
            case .mangaDex: return "MangaDex"
            case .mangaFire: return "MangaFire"
            case .graphite: return "Graphite"
            case .sepia: return "Sepia"
            case .system: return "System"
        }
    }

    /// Accent color used when the user hasn't picked one.
    var accentHex: String {
        switch self {
            case .mangaBee: return "FF6740"
            case .mangaDex: return "FF6740"
            case .mangaFire: return "F5A623"
            case .graphite: return "6C8DFF"
            case .sepia: return "C1723C"
            case .system: return "FF6740"
        }
    }

    /// Light or dark look the preset is designed around.
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
            case .mangaDex, .sepia: return .light
            case .mangaFire, .graphite: return .dark
            case .mangaBee, .system: return .unspecified
        }
    }

    /// Backdrop behind the app chrome.
    var canvas: UIColor {
        switch self {
            case .mangaBee: return .themed(light: 0xFFFFFF, dark: 0x0E0E12)
            case .mangaDex: return .themed(light: 0xF4F4F7, dark: 0x141519)
            case .mangaFire: return .themed(light: 0xFFFFFF, dark: 0x0E0E12)
            case .graphite: return .themed(light: 0xF2F3F5, dark: 0x0B0C0F)
            case .sepia: return .themed(light: 0xFAF3E7, dark: 0x1C1915)
            case .system: return .systemBackground
        }
    }

    /// Cards and rows that sit on top of the canvas.
    var surface: UIColor {
        switch self {
            case .mangaBee: return .themed(light: 0xF4F4F6, dark: 0x17181E)
            case .mangaDex: return .themed(light: 0xFFFFFF, dark: 0x1D1E24)
            case .mangaFire: return .themed(light: 0xF7F7F9, dark: 0x17181E)
            case .graphite: return .themed(light: 0xFFFFFF, dark: 0x15171C)
            case .sepia: return .themed(light: 0xFFFBF3, dark: 0x252019)
            case .system: return .secondarySystemBackground
        }
    }
}

/// Hand-picked accent colors offered in the appearance settings.
enum ThemeAccent: String, CaseIterable, Identifiable {
    case orange
    case ember
    case amber
    case rose
    case violet
    case blue
    case teal
    case green
    case slate

    var id: String { rawValue }

    var title: String {
        switch self {
            case .orange: return "Orange"
            case .ember: return "Ember"
            case .amber: return "Amber"
            case .rose: return "Rose"
            case .violet: return "Violet"
            case .blue: return "Blue"
            case .teal: return "Teal"
            case .green: return "Green"
            case .slate: return "Slate"
        }
    }

    var hex: String {
        switch self {
            case .orange: return "FF6740"
            case .ember: return "E5484D"
            case .amber: return "F5A623"
            case .rose: return "D6409F"
            case .violet: return "6C8DFF"
            case .blue: return "2E90FA"
            case .teal: return "12A594"
            case .green: return "30A46C"
            case .slate: return "7C7C88"
        }
    }
}

// MARK: - Theme

/// A resolved snapshot of the current appearance settings.
struct AidokuTheme {
    var preset: ThemePreset
    var accent: UIColor
    var canvas: UIColor
    var surface: UIColor
    var cornerRadius: CGFloat
    var showsCoverBorder: Bool
    /// Set while browsing a known source, so views can follow its website.
    var sourceStyle: SourceStyle? = nil

    static let fallback = AidokuTheme(
        preset: .mangaBee,
        accent: UIColor(hex: ThemePreset.mangaBee.accentHex),
        canvas: ThemePreset.mangaBee.canvas,
        surface: ThemePreset.mangaBee.surface,
        cornerRadius: 12,
        showsCoverBorder: true
    )

    /// Radius used by covers, capped so tall covers stay card-like.
    var coverRadius: CGFloat { min(max(0, cornerRadius), 14) }

    /// The same theme repainted in the colors and shapes of a source's website.
    func applying(_ style: SourceStyle, dark: Bool) -> AidokuTheme {
        var theme = self
        theme.accent = UIColor(rgb: dark ? style.accentDark : style.accentLight)
        theme.canvas = .themed(light: style.canvasLight, dark: style.canvasDark)
        theme.surface = .themed(light: style.surfaceLight, dark: style.surfaceDark)
        theme.cornerRadius = style.coverRadius
        theme.showsCoverBorder = style.cards == .outlined
        theme.sourceStyle = style
        return theme
    }
}

// MARK: - Theme Manager

/// Reads the appearance settings, applies them to the app chrome, and notifies views about changes.
final class ThemeManager: NSObject {
    static let shared = ThemeManager()

    private(set) var theme = AidokuTheme.fallback
    private var lastSignature = ""

    private override init() {
        super.init()
        reload()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(defaultsDidChange),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
    }

    var preset: ThemePreset {
        ThemePreset(rawValue: AppSettings.appearance.themePreset.get()) ?? .system
    }

    /// Empty means "use the accent that comes with the selected theme".
    var accentHex: String {
        let custom = AppSettings.appearance.accentHex.get().trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? preset.accentHex : custom
    }

    var userInterfaceStyle: UIUserInterfaceStyle {
        if AppSettings.appearance.useSystemAppearance.get() {
            return .unspecified
        }
        return AppSettings.appearance.appearance.get() == 0 ? .light : .dark
    }

    /// True when the app is currently drawing its dark palette.
    var isDarkAppearance: Bool {
        if AppSettings.appearance.useSystemAppearance.get() {
            return (windows.first?.traitCollection.userInterfaceStyle ?? .light) == .dark
        }
        return AppSettings.appearance.appearance.get() == 1
    }

    /// Re-reads the settings and restyles the app.
    func reload() {
        var resolved = AidokuTheme(
            preset: preset,
            accent: UIColor(hex: accentHex),
            canvas: preset.canvas,
            surface: preset.surface,
            cornerRadius: CGFloat(AppSettings.appearance.cornerRadius.get()),
            showsCoverBorder: AppSettings.appearance.coverBorder.get(),
            sourceStyle: nil
        )
        // while browsing a known source, look like that source's website
        if let style = SourceThemeManager.shared.activeStyle {
            resolved = resolved.applying(style, dark: isDarkAppearance)
        }
        theme = resolved
        lastSignature = signature
        applyUserInterfaceStyle()
        applyGlobalAppearance()
        for window in windows {
            apply(to: window)
        }
        NotificationCenter.default.post(name: .aidokuThemeDidChange, object: nil)
    }

    /// Applies the tint, the light/dark preference and the bar styling to a window.
    func apply(to window: UIWindow) {
        window.tintColor = theme.accent
        window.overrideUserInterfaceStyle = userInterfaceStyle
        guard let root = window.rootViewController else { return }
        refreshChrome(in: root)
    }

    func applyUserInterfaceStyle() {
        let style = userInterfaceStyle
        for window in windows {
            window.overrideUserInterfaceStyle = style
        }
    }

    /// Appearance proxies so bars created later (after a tab is opened, for example) pick up the theme.
    func applyGlobalAppearance() {
        let navigationAppearance = makeNavigationBarAppearance()
        let navigationBar = UINavigationBar.appearance()
        navigationBar.standardAppearance = navigationAppearance
        navigationBar.compactAppearance = navigationAppearance
        navigationBar.scrollEdgeAppearance = navigationAppearance
        navigationBar.compactScrollEdgeAppearance = navigationAppearance
        navigationBar.tintColor = theme.accent

        if #unavailable(iOS 26.0) {
            let tabBarAppearance = makeTabBarAppearance()
            let tabBar = UITabBar.appearance()
            tabBar.standardAppearance = tabBarAppearance
            tabBar.scrollEdgeAppearance = tabBarAppearance
            tabBar.tintColor = theme.accent
        }
    }

    // MARK: Chrome

    private var windows: [UIWindow] {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
    }

    private func refreshChrome(in viewController: UIViewController) {
        if let tabBarController = viewController as? UITabBarController, tabBarController.isViewLoaded {
            tabBarController.tabBar.tintColor = theme.accent
            if #unavailable(iOS 26.0) {
                tabBarController.tabBar.standardAppearance = makeTabBarAppearance()
            }
        }
        if let navigationController = viewController as? UINavigationController {
            navigationController.navigationBar.standardAppearance = makeNavigationBarAppearance()
            navigationController.navigationBar.scrollEdgeAppearance = makeNavigationBarAppearance()
            navigationController.navigationBar.tintColor = theme.accent
            if navigationController.isViewLoaded {
                refreshBackgrounds(in: navigationController.view)
            }
        }
        for child in viewController.children {
            refreshChrome(in: child)
        }
    }

    /// Best-effort canvas color for plain list and grid backgrounds.
    private func refreshBackgrounds(in view: UIView) {
        if let collectionView = view as? UICollectionView, collectionView.backgroundColor?.isSystemSurface == true {
            collectionView.backgroundColor = theme.canvas
        } else if let tableView = view as? UITableView, tableView.backgroundColor?.isSystemSurface == true {
            tableView.backgroundColor = theme.canvas
        }
        for subview in view.subviews {
            refreshBackgrounds(in: subview)
        }
    }

    private func makeNavigationBarAppearance() -> UINavigationBarAppearance {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = theme.canvas
        appearance.shadowColor = .clear
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        appearance.largeTitleTextAttributes = [
            .foregroundColor: UIColor.label,
            .font: UIFont.systemFont(ofSize: 32, weight: .bold)
        ]
        return appearance
    }

    private func makeTabBarAppearance() -> UITabBarAppearance {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = theme.surface
        appearance.shadowColor = .clear
        appearance.stackedLayoutAppearance.normal.iconColor = .secondaryLabel
        appearance.stackedLayoutAppearance.normal.titleTextAttributes = [.foregroundColor: UIColor.secondaryLabel]
        appearance.stackedLayoutAppearance.selected.iconColor = theme.accent
        appearance.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: theme.accent]
        return appearance
    }

    // MARK: Change Detection

    private var signature: String {
        [
            AppSettings.appearance.themePreset.get(),
            AppSettings.appearance.accentHex.get(),
            String(AppSettings.appearance.cornerRadius.get()),
            String(AppSettings.appearance.coverBorder.get()),
            String(AppSettings.appearance.useSystemAppearance.get()),
            String(AppSettings.appearance.appearance.get())
        ].joined(separator: "|")
    }

    @objc private func defaultsDidChange() {
        guard signature != lastSignature else { return }
        reload()
    }
}

// MARK: - Colors

extension UIColor {
    /// Creates a color from a hex string ("#FF6740", "FF6740", "F64" or "FF6740FF").
    convenience init(hex: String) {
        var raw = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("#") {
            raw.removeFirst()
        }
        if raw.count == 3 {
            raw = raw.map { "\($0)\($0)" }.joined()
        }
        guard raw.count == 6 || raw.count == 8, let value = UInt64(raw, radix: 16) else {
            self.init(white: 0.5, alpha: 1)
            return
        }
        if raw.count == 6 {
            self.init(rgb: UInt32(value))
        } else {
            self.init(
                red: CGFloat((value >> 24) & 0xFF) / 255,
                green: CGFloat((value >> 16) & 0xFF) / 255,
                blue: CGFloat((value >> 8) & 0xFF) / 255,
                alpha: CGFloat(value & 0xFF) / 255
            )
        }
    }

    /// Creates a color from a 24-bit rgb value.
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }

    /// Creates a color that resolves differently in light and dark mode.
    static func themed(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light)
        }
    }

    /// True for the plain system backgrounds the theme is allowed to repaint.
    var isSystemSurface: Bool {
        self == .systemBackground || self == .secondarySystemBackground || self == .systemGroupedBackground
    }
}
