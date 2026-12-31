//
//  MacAppearance.swift
//  Aidoku (macOS)
//
//  Applies the app appearance setting (system / light / dark) via NSApp.appearance,
//  the macOS counterpart of overriding the iOS window's userInterfaceStyle.
//

#if os(macOS)
import AppKit

@MainActor
enum MacAppearance {
    static func apply() {
        if AppSettings.appearance.useSystemAppearance.get() {
            NSApp.appearance = nil
        } else {
            NSApp.appearance = NSAppearance(named: AppSettings.appearance.appearance.get() == 0 ? .aqua : .darkAqua)
        }
    }
}
#endif
