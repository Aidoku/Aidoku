//
//  LoginShimViewController.swift
//  Aidoku
//
//  Created by Skitty on 9/20/25.
//

import AuthenticationServices
#if canImport(UIKit)
import UIKit

class LoginShimViewController: UIViewController, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        ASPresentationAnchor()
    }
}
#else
import AppKit

class LoginShimViewController: NSViewController, ASWebAuthenticationPresentationContextProviding {
    override func loadView() {
        view = NSView()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // present the web login sheet on the window the user is working in
        MainActor.assumeIsolated { NSApp.keyWindow ?? NSApp.mainWindow } ?? ASPresentationAnchor()
    }
}
#endif
