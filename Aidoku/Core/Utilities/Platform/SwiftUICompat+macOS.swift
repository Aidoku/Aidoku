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

// MARK: - EditMode

/// Mirrors SwiftUI's iOS-only `EditMode`. Views that toggle it get the same state
/// machine on macOS; list multi-selection works without an explicit edit mode on macOS.
enum EditMode: Sendable, Hashable {
    case inactive, transient, active

    var isEditing: Bool { self != .inactive }
}

private struct EditModeKey: EnvironmentKey {
    static let defaultValue: Binding<EditMode>? = nil
}

extension EnvironmentValues {
    var editMode: Binding<EditMode>? {
        get { self[EditModeKey.self] }
        set { self[EditModeKey.self] = newValue }
    }
}

/// Stand-in for the iOS `EditButton`.
struct EditButton: View {
    @Environment(\.editMode) private var editMode

    var body: some View {
        Button(editMode?.wrappedValue.isEditing == true ? NSLocalizedString("DONE") : NSLocalizedString("EDIT")) {
            withAnimation {
                editMode?.wrappedValue = editMode?.wrappedValue.isEditing == true ? .inactive : .active
            }
        }
    }
}

// MARK: - Toolbar placements

extension ToolbarItemPlacement {
    static var topBarLeading: ToolbarItemPlacement { .navigation }
    static var topBarTrailing: ToolbarItemPlacement { .primaryAction }
    static var navigationBarLeading: ToolbarItemPlacement { .navigation }
    static var navigationBarTrailing: ToolbarItemPlacement { .primaryAction }
    /// macOS has no bottom bar; items join the window toolbar.
    static var bottomBar: ToolbarItemPlacement { .automatic }
}

// MARK: - Full screen covers

extension View {
    /// macOS has no full-screen cover; present as a large, resizable sheet.
    /// TODO(macOS-port): the reader uses its own window-filling presentation instead.
    func fullScreenCover<Content: View>(
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content()
                .frame(minWidth: 640, idealWidth: 900, minHeight: 480, idealHeight: 700)
        }
    }

    func fullScreenCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        sheet(item: item, onDismiss: onDismiss) { item in
            content(item)
                .frame(minWidth: 640, idealWidth: 900, minHeight: 480, idealHeight: 700)
        }
    }
}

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
// MARK: - Keyboard traits (iOS-only; no meaning for a Mac keyboard)

/// Stand-in for SwiftUI's iOS-only `TextInputAutocapitalization`.
struct TextInputAutocapitalization: Sendable {
    static let never = Self()
    static let words = Self()
    static let sentences = Self()
    static let characters = Self()
}

extension View {
    func keyboardType(_ type: UIKeyboardType) -> some View {
        self
    }

    func textInputAutocapitalization(_ autocapitalization: TextInputAutocapitalization?) -> some View {
        self
    }
}
#endif
