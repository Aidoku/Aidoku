//
//  YearInReviewRecapCarousel.swift
//  Aidoku
//
//  Created by skitty on 11/29/26.
//

import SwiftUI

final class YearInReviewCarouselView: UIView {
    private let scrollView = TrackingScrollView()
    var onSelectionChanged: ((Int) -> Void)?
    private var isAnimating = false

    private let spacing: CGFloat = 16
    private var images: [YearInReviewRecapImage] = []
    private var controls: [ImageControl] = []
    private var pendingImages: [YearInReviewRecapImage]?
    private var requestedImageSize: CGSize = .zero
    private var imageSize: CGSize = .zero
    private var previousBoundsSize: CGSize = .zero
    private var lastPublishedID: Int?

    private var stride: CGFloat { imageSize.width + spacing }
    private var isScrolling: Bool {
        scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating || isAnimating
    }

    private var centeredID: Int? {
        guard !images.isEmpty, imageSize.width > 0 else { return nil }
        let index = min(max(Int((scrollView.contentOffset.x / stride).rounded()), 0), images.count - 1)
        return images[index].id
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        scrollView.clipsToBounds = false
        scrollView.delegate = self
        scrollView.isPagingEnabled = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.decelerationRate = .fast
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.canCancelContentTouches = true
        scrollView.scrollsToTop = false
        scrollView.onTrackingBegan = { [weak self] in
            self?.cancelAnimation()
        }
        scrollView.onTrackingEnded = { [weak self] in
            self?.flushLayoutAfterTracking()
        }
        addSubview(scrollView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(images: [YearInReviewRecapImage], imageSize: CGSize) {
        let previousImages = pendingImages ?? self.images
        if previousImages.count != images.count {
            pendingImages = images
        }
        requestedImageSize = imageSize
        setNeedsLayout()
    }

    func dismantle() {
        scrollView.delegate = nil
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
        onSelectionChanged = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        guard
            !isScrolling,
            bounds.width > 0,
            bounds.height > 0,
            requestedImageSize.width > 0,
            requestedImageSize.height > 0
        else {
            return
        }
        updateLayout()
    }

    private func updateLayout() {
        guard imageSize != requestedImageSize || previousBoundsSize != bounds.size || pendingImages != nil else {
            return
        }

        let selectedID = centeredID ?? lastPublishedID

        // update image views
        if let pendingImages {
            controls.forEach { $0.removeFromSuperview() }
            images = pendingImages
            controls = images.enumerated().map { index, image in
                let control = ImageControl(image: image.image, index: index)
                control.addTarget(self, action: #selector(selectImage(_:)), for: .touchUpInside)
                control.onTrackingBegan = { [weak self] in
                    self?.cancelAnimation()
                }
                control.onTrackingEnded = { [weak self] in
                    self?.flushLayoutAfterTracking()
                }
                scrollView.addSubview(control)
                return control
            }
            self.pendingImages = nil
        }

        // update scroll view bounds
        imageSize = requestedImageSize
        previousBoundsSize = bounds.size

        scrollView.frame = CGRect(
            x: (bounds.width - stride) / 2,
            y: (bounds.height - imageSize.height) / 2,
            width: stride,
            height: imageSize.height
        )
        scrollView.contentSize = CGSize(width: CGFloat(images.count) * stride, height: imageSize.height)
        for (index, control) in controls.enumerated() {
            control.frame = CGRect(
                x: CGFloat(index) * stride + spacing / 2,
                y: 0,
                width: imageSize.width,
                height: imageSize.height
            )
        }

        // update selected image index
        let index = images.firstIndex { $0.id == selectedID } ?? 0
        scrollView.setContentOffset(CGPoint(x: CGFloat(index) * stride, y: 0), animated: false)
        if let id = centeredID, id != lastPublishedID {
            Task { @MainActor [weak self] in
                guard let self, !self.isScrolling, self.centeredID == id else { return }
                self.publishSelection()
            }
        }
    }

    private func scroll(to id: Int) {
        guard let index = images.firstIndex(where: { $0.id == id }) else { return }
        let target = CGPoint(x: CGFloat(index) * stride, y: 0)
        guard abs(target.x - scrollView.contentOffset.x) > 0.5 else {
            isAnimating = false
            scrollView.setContentOffset(target, animated: false)
            finishScrolling()
            return
        }
        isAnimating = true
        scrollView.setContentOffset(target, animated: true)
    }

    private func finishScrolling() {
        isAnimating = false
        setNeedsLayout()
        layoutIfNeeded()
        publishSelection()
    }

    private func cancelAnimation() {
        guard isAnimating else { return }
        isAnimating = false
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
    }

    private func flushLayoutAfterTracking() {
        Task { @MainActor [weak self] in
            guard let self, !self.isScrolling else { return }
            if let id = self.centeredID {
                self.scroll(to: id)
            } else {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
        }
    }

    private func publishSelection() {
        guard let id = centeredID, id != lastPublishedID else { return }
        lastPublishedID = id
        onSelectionChanged?(id)
    }

    @objc private func selectImage(_ sender: UIControl) {
        guard images.indices.contains(sender.tag) else { return }
        scroll(to: images[sender.tag].id)
    }
}

extension YearInReviewCarouselView: UIScrollViewDelegate {
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isAnimating = false
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !decelerate, let id = centeredID else { return }
        scroll(to: id)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        finishScrolling()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating else { return }
        finishScrolling()
    }
}

extension YearInReviewCarouselView {
    private final class TrackingScrollView: UIScrollView {
        var onTrackingBegan: (() -> Void)?
        var onTrackingEnded: (() -> Void)?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event)
            onTrackingBegan?()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            onTrackingEnded?()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesCancelled(touches, with: event)
            onTrackingEnded?()
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            if super.point(inside: point, with: event) { return true }
            guard let superview else { return false }
            return superview.bounds.contains(convert(point, to: superview))
        }

        override func touchesShouldCancel(in view: UIView) -> Bool {
            view is UIControl || super.touchesShouldCancel(in: view)
        }
    }

    private final class ImageControl: UIControl {
        private let imageView = UIImageView()
        var onTrackingBegan: (() -> Void)?
        var onTrackingEnded: (() -> Void)?

        init(image: UIImage, index: Int) {
            super.init(frame: .zero)
            imageView.image = image
            imageView.contentMode = .scaleAspectFit
            imageView.layer.cornerRadius = 8
            imageView.clipsToBounds = true
            imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            imageView.frame = bounds
            addSubview(imageView)
            tag = index
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            let tracking = super.beginTracking(touch, with: event)
            onTrackingBegan?()
            return tracking
        }

        override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
            super.endTracking(touch, with: event)
            onTrackingEnded?()
        }

        override func cancelTracking(with event: UIEvent?) {
            super.cancelTracking(with: event)
            onTrackingEnded?()
        }
    }
}

struct YearInReviewRecapCarousel: UIViewRepresentable {
    let images: [YearInReviewRecapImage]
    let imageSize: CGSize
    let onSelectionChanged: (Int) -> Void

    func makeUIView(context: Context) -> YearInReviewCarouselView {
        YearInReviewCarouselView()
    }

    func updateUIView(_ view: YearInReviewCarouselView, context: Context) {
        view.onSelectionChanged = onSelectionChanged
        view.update(images: images, imageSize: imageSize)
    }

    static func dismantleUIView(_ view: YearInReviewCarouselView, coordinator: ()) {
        view.dismantle()
    }
}
