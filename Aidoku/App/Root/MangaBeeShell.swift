//
//  MangaBeeShell.swift
//  Aidoku
//
//  MangaBee has no tab bar. The tab bar controller stays in place because the rest
//  of the app reaches its tabs programmatically, but every bar it draws is taken out
//  of the view hierarchy, so no iOS version can put it on screen.
//

import UIKit

final class MangaBeeShellController: TabBarController {
    override func viewDidLoad() {
        super.viewDidLoad()
        removeTabBar()
        hideHomeNavigationBar()
        addSearchHomeButton()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        removeTabBar()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        removeTabBar()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        removeTabBar()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        removeTabBar()
    }

    // MARK: Tab bar

    /// Hiding the bar is not enough on every version: newer systems draw the bar in a
    /// platter of their own next to it, so anything bar shaped is detached from the
    /// hierarchy. Whatever tries to bring it back loses it on the next layout pass.
    private func removeTabBar() {
        if #available(iOS 18.0, *) {
            if !isTabBarHidden {
                isTabBarHidden = true
            }
        }
        detachBarViews(in: view)
        guard tabBar.superview != nil else { return }
        tabBar.isUserInteractionEnabled = false
        tabBar.isHidden = true
        tabBar.removeFromSuperview()
    }

    private func detachBarViews(in container: UIView) {
        for subview in container.subviews where isBarView(subview) {
            subview.isUserInteractionEnabled = false
            subview.isHidden = true
            subview.removeFromSuperview()
        }
    }

    private func isBarView(_ view: UIView) -> Bool {
        if view is UITabBar {
            return true
        }
        let name = String(describing: type(of: view))
        return name.contains("TabBar") && !name.contains("Item")
    }

    // MARK: Navigation bar

    private var homeNavigationController: UINavigationController? {
        viewControllers?.first as? UINavigationController
    }

    private var searchNavigationController: UINavigationController? {
        viewControllers?
            .compactMap { $0 as? UINavigationController }
            .first { $0.viewControllers.first is SearchViewController }
    }

    /// The feed draws its own header, so it starts at the top edge.
    private func hideHomeNavigationBar() {
        homeNavigationController?.setNavigationBarHidden(true, animated: false)
    }

    /// Search lives in its own tab, so it needs a way back to the feed.
    private func addSearchHomeButton() {
        guard
            let searchNavigationController,
            let searchRoot = searchNavigationController.viewControllers.first,
            searchRoot.navigationItem.leftBarButtonItem == nil
        else { return }
        searchRoot.navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "house"),
            style: .plain,
            target: self,
            action: #selector(returnToFeed)
        )
    }

    @objc private func returnToFeed() {
        if #available(iOS 26.0, *), let first = tabs.first {
            selectedTab = first
        } else {
            selectedIndex = 0
        }
    }
}
