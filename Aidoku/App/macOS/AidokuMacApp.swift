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

        // Reader windows (one per series). Sessions hold live source objects, so they
        // are not restored at relaunch.
        WindowGroup(id: MacReaderWindow.sceneID, for: UUID.self) { $sessionID in
            MacReaderWindow(sessionID: sessionID)
                .environmentObject(appDelegate)
                .tint(.pink)
        }
        .defaultSize(width: 900, height: 1100)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .commandsRemoved()
    }
}
#endif
