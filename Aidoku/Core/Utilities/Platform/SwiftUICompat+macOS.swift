//
//  SwiftUICompat+macOS.swift
//  Aidoku (macOS)
//
//  No-op stand-ins for iOS-only SwiftUI modifiers so shared views compile on
//  native macOS. This file is empty on iOS / Mac Catalyst.
//
//  TODO(macOS-port): revisit each no-op if a macOS-native equivalent emerges.
//

#if os(macOS)
import SwiftUI

/// Mirrors `NavigationBarItem.TitleDisplayMode`, which is unavailable on macOS.
enum NavigationBarTitleDisplayModeCompat {
    case automatic, inline, large
}

extension View {
    /// macOS windows have no large/inline navigation bar title distinction.
    func navigationBarTitleDisplayMode(_ displayMode: NavigationBarTitleDisplayModeCompat) -> some View {
        self
    }

    /// `listRowSpacing` is iOS-only; macOS list rows have fixed spacing.
    func listRowSpacing(_ spacing: CGFloat?) -> some View {
        self
    }
}
#endif
