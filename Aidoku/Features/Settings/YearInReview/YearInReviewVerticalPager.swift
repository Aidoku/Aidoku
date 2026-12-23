//
//  YearInReviewVerticalPager.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

struct YearInReviewVerticalPager<PageContent: View>: UIViewControllerRepresentable {
    let path: NavigationCoordinator
    @Binding var selection: Int
    let headerCenterOffset: CGFloat
    let onNavigationBarFrameChanged: (CGRect) -> Void
    let onTransitionStart: (Int, Int) -> Void
    let onHeaderPageChanged: (Int) -> Void
    let onSettling: (Int) -> Void
    let onSettled: (Int) -> Void
    let pages: [PageContent]

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = YearInReviewPageController(transitionStyle: .scroll, navigationOrientation: .vertical)
        path.rootViewController = controller
        controller.onNavigationBarFrameChanged = { [weak coordinator = context.coordinator] frame in
            coordinator?.parent.onNavigationBarFrameChanged(frame)
        }
        controller.view.backgroundColor = .clear
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        controller.setViewControllers([context.coordinator.controllers[selection]], direction: .forward, animated: false)
        context.coordinator.observeScrolling(in: controller)
        return controller
    }

    static func dismantleUIViewController(_ controller: UIPageViewController, coordinator: Coordinator) {
        controller.delegate = nil
        controller.dataSource = nil
        (controller as? YearInReviewPageController)?.onNavigationBarFrameChanged = nil

        coordinator.stopObserving()
        if coordinator.parent.path.rootViewController === controller {
            coordinator.parent.path.rootViewController = nil
        }
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        for (index, page) in pages.enumerated() {
            coordinator.controllers[index].rootView = page
        }

        // handle programmatic selection change
        guard
            !coordinator.isTransitioning,
            let current = controller.viewControllers?.first,
            let index = coordinator.controllers.firstIndex(where: { $0 === current }),
            index != selection
        else {
            return
        }
        coordinator.beginTransition(from: index, to: selection)
        controller.setViewControllers(
            [coordinator.controllers[selection]],
            direction: selection > index ? .forward : .reverse,
            animated: true
        ) { finished in
            coordinator.pageViewController(
                controller,
                didFinishAnimating: true,
                previousViewControllers: [],
                transitionCompleted: finished
            )
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: YearInReviewVerticalPager
        let controllers: [UIHostingController<PageContent>]
        var isTransitioning = false
        var transitionStartIndex = 0
        var transitionTargetIndex: Int?
        private var scrollObservation: NSKeyValueObservation?
        private weak var panGesture: UIPanGestureRecognizer?
        private var headerPageIndex = 0

        init(parent: YearInReviewVerticalPager) {
            self.parent = parent
            controllers = parent.pages.map {
                let controller = UIHostingController(rootView: $0, ignoreSafeArea: true)
                controller.view.backgroundColor = .clear
                return controller
            }
        }

        func observeScrolling(in controller: UIPageViewController) {
            guard let scrollView = controller.view.subviews.compactMap({ $0 as? UIScrollView }).first else { return }
            if #available(iOS 26, *) {
                scrollView.topEdgeEffect.isHidden = true
            }
            panGesture = scrollView.panGestureRecognizer
            panGesture?.addTarget(self, action: #selector(panChanged(_:)))
            scrollObservation = scrollView.observe(\.contentOffset, options: .new) { [weak self] scrollView, _ in
                guard let self, self.isTransitioning, scrollView.bounds.height > 0 else { return }
                let height = scrollView.bounds.height
                let displacement = scrollView.contentOffset.y / height - 1
                let headerPosition = Double(self.transitionStartIndex) + displacement + self.parent.headerCenterOffset / height
                let index = min(max(Int(floor(headerPosition)), 0), self.controllers.count - 1)
                guard index != self.headerPageIndex else { return }
                self.headerPageIndex = index
                Task { @MainActor [weak self] in
                    guard let self, self.isTransitioning, self.headerPageIndex == index else { return }
                    self.parent.onHeaderPageChanged(index)
                }
            }
        }

        func stopObserving() {
            isTransitioning = false
            transitionTargetIndex = nil
            scrollObservation?.invalidate()
            scrollObservation = nil
            panGesture?.removeTarget(self, action: #selector(panChanged(_:)))
            panGesture = nil
        }

        @objc private func panChanged(_ gesture: UIPanGestureRecognizer) {
            guard gesture.state == .ended else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isTransitioning, let target = self.transitionTargetIndex else { return }
                self.transitionTargetIndex = nil
                self.parent.onSettling(target)
            }
        }

        func pageViewController(_ controller: UIPageViewController, viewControllerBefore current: UIViewController) -> UIViewController? {
            adjacent(to: current, offset: -1)
        }

        func pageViewController(_ controller: UIPageViewController, viewControllerAfter current: UIViewController) -> UIViewController? {
            adjacent(to: current, offset: 1)
        }

        private func adjacent(to current: UIViewController, offset: Int) -> UIViewController? {
            guard let index = controllers.firstIndex(where: { $0 === current }) else { return nil }
            return controllers[safe: index + offset]
        }

        func pageViewController(_ controller: UIPageViewController, willTransitionTo pending: [UIViewController]) {
            guard
                let current = controller.viewControllers?.first,
                let source = controllers.firstIndex(where: { $0 === current }),
                let target = pending.first,
                let destination = controllers.firstIndex(where: { $0 === target })
            else {
                return
            }
            beginTransition(from: source, to: destination)
        }

        func beginTransition(from source: Int, to destination: Int) {
            transitionStartIndex = source
            transitionTargetIndex = destination
            isTransitioning = true
            Task { @MainActor [weak self] in
                guard let self, self.isTransitioning else { return }
                self.parent.onTransitionStart(source, destination)
            }
        }

        func pageViewController(
            _ controller: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            isTransitioning = false
            guard
                let current = controller.viewControllers?.first,
                let index = controllers.firstIndex(where: { $0 === current })
            else {
                return
            }
            transitionTargetIndex = nil
            headerPageIndex = index
            parent.onSettled(index)
            if parent.selection != index {
                parent.selection = index
            }
        }
    }
}

// helper view to grab the location of the navigation bar header for positioning
struct YearInReviewHeaderAnchor: UIViewRepresentable {
    let path: NavigationCoordinator

    func makeUIView(context: Context) -> AnchorView {
        AnchorView()
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        view.path = path
        Task { @MainActor [weak view] in
            view?.registerAnchor()
        }
    }

    final class AnchorView: UIView {
        weak var path: NavigationCoordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            registerAnchor()
        }

        func registerAnchor() {
            guard
                window != nil,
                let controller = path?.rootViewController as? YearInReviewPageController,
                controller.headerAnchor !== self
            else {
                return
            }
            controller.headerAnchor = self
            controller.view.setNeedsLayout()
        }
    }
}

private final class YearInReviewPageController: UIPageViewController {
    var onNavigationBarFrameChanged: ((CGRect) -> Void)?
    weak var headerAnchor: UIView?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        let usesVerticalBar: Bool
        if #available(iOS 27.1, visionOS 27.1, *) {
            usesVerticalBar = traitCollection.verticalBarEdge != .unspecified
        } else {
            usesVerticalBar = false
        }
        Task { @MainActor [weak self] in
            guard let self, !self.view.bounds.isEmpty else { return }
            var frame = CGRect(
                x: self.view.bounds.minX,
                y: self.view.bounds.minY,
                width: self.view.bounds.width,
                height: YearInReviewHeader.height
            )
            if usesVerticalBar {
                // on iphone duo add extra space at the top since there's no status bar safe area
                frame.origin.y += 24
            } else if let navigationBar = self.navigationController?.navigationBar, !navigationBar.isHidden {
                // find anchor location (center of title area in navbar)
                let barFrame = navigationBar.convert(navigationBar.bounds, to: self.view)
                let visibleFrame = barFrame.intersection(self.view.bounds)
                if !visibleFrame.isEmpty, visibleFrame.width > visibleFrame.height {
                    frame = visibleFrame
                    if let anchor = self.headerAnchor, anchor.window === self.view.window {
                        let anchorFrame = anchor.convert(anchor.bounds, to: self.view)
                        let center = CGPoint(x: anchorFrame.midX, y: anchorFrame.midY)
                        if !anchorFrame.isEmpty, visibleFrame.contains(center) {
                            frame.origin.y = center.y - YearInReviewHeader.height / 2
                        }
                    }
                }
            }
            // constrain to horizontal safe area (prevent displaying behind dynamic island in landscape)
            let safeAreaFrame = self.view.safeAreaLayoutGuide.layoutFrame
            let minX = max(frame.minX, safeAreaFrame.minX)
            let maxX = min(frame.maxX, safeAreaFrame.maxX)
            frame.origin.x = minX
            frame.size.width = max(0, maxX - minX)

            self.onNavigationBarFrameChanged?(frame)
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        view.setNeedsLayout()
    }
}
