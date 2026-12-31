//
//  WebViewViewController.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 2/12/23.
//

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import WebKit

#if os(macOS)
// macOS: plain NSViewController presented as a sheet (BaseViewController is UIKit-only).
class WebViewViewController: NSViewController, WKNavigationDelegate {
    let request: URLRequest
    var handler: PopupWebViewHandler?

    init(request: URLRequest, handler: PopupWebViewHandler? = nil) {
        self.request = request
        self.handler = handler
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 700))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        handler?.navigated(webView: webView, for: request)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        handler?.canceled(request: request)
        handler = nil
    }
}
#else
class WebViewViewController: BaseViewController, WKNavigationDelegate {
    let request: URLRequest
    var handler: PopupWebViewHandler?

    init(request: URLRequest, handler: PopupWebViewHandler? = nil) {
        self.request = request
        self.handler = handler
        super.init()
    }

    override func configure() {
        view.backgroundColor = .systemBackground
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        handler?.navigated(webView: webView, for: request)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        handler?.canceled(request: request)
        handler = nil
    }
}
#endif
