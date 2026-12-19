//
//  AppearanceSettings.swift
//  Aidoku
//
//  Created by skitty on 8/29/26.
//

import UIKit

struct AppearanceSettings: Sendable {
    var keys: [any SettingsDefault] {
        [
            useSystemAppearance,
            appearance,
            themePreset,
            accentHex,
            cornerRadius,
            coverBorder,
            layout,
            customPortraitRows,
            customLandscapeRows
        ]
    }

    let useSystemAppearance = SettingsKey<Bool>("General.useSystemAppearance", default: true)
    let appearance = SettingsKey<Int>("General.appearance", default: 0)

    // appearance page
    // the key moved so the MangaBee look becomes the default for existing installs too
    let themePreset = SettingsKey<String>("Appearance.themePreset.v2", default: ThemePreset.mangaBee.rawValue)
    /// Empty means "use the accent that comes with the selected theme".
    let accentHex = SettingsKey<String>("Appearance.accentHex", default: "")
    let cornerRadius = SettingsKey<Double>("Appearance.cornerRadius", default: 12)
    let coverBorder = SettingsKey<Bool>("Appearance.coverBorder", default: true)

    let layout = SettingsKey<Layout>("Appearance.layout", default: .standard)
    let customPortraitRows = SettingsKey<Int>("Appearance.customPortraitRows", default: UIDevice.current.userInterfaceIdiom == .pad ? 5 : 2)
    let customLandscapeRows = SettingsKey<Int>("Appearance.customLandscapeRows", default: UIDevice.current.userInterfaceIdiom == .pad ? 6 : 4)
}
