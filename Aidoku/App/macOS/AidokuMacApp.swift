//
//  AidokuMacApp.swift
//  Aidoku (macOS)
//
//  Native macOS entry point. On iOS/Mac Catalyst the UIKit AppDelegate is @main.
//

#if os(macOS)
import SwiftUI

@main
struct AidokuMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            MacRootView()
                .environmentObject(appDelegate)
                .tint(.pink)
                .frame(minWidth: 480, minHeight: 480)
        }
        .windowResizability(.contentMinSize)
    }
}
#endif
