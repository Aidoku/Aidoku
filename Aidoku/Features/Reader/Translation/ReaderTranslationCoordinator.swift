import SwiftUI
import UIKit

@MainActor
final class ReaderTranslationCoordinator: NSObject, UIAdaptivePresentationControllerDelegate {
    private weak var owner: ReaderViewController?
    private weak var progress: UIViewController?
    private var job: UUID?
    private var activeConfig = PageTranslationConfig.current
    private var debounce: Task<Void, Never>?
    private var paused = false
    private let preparation = PagePreparation()
    private var warmup: Task<Void, Never>?
    private var previewOverlay: PageTranslationOverlay?
    private weak var nextAttempt: UIImage?
    private var prefetching = false
    private var ready: ([PageTextBlock], [String])?
    private var used = false

    private var nextImage: UIImage? {
        (owner?.reader as? ReaderPagedViewController)?.nextTranslationImage
            ?? (owner?.reader as? ReaderWebtoonViewController)?.nextTranslationImage
    }

    private var canPrepare: Bool {
        owner?.viewIfLoaded?.window != nil && owner?.presentedViewController == nil &&
            UIApplication.shared.applicationState == .active
    }

    func background() {
        if activeConfig.provider != .shortcut { stop() }
    }

    func stop() {
        cancel(retryOnReturn: true)
        warmup?.cancel()
        preparation.reset()
        nextAttempt = nil
        ready = nil
    }
    private var automaticJob = false
    private weak var automaticView: UIImageView?
    private weak var automaticImage: UIImage?
    private let attempted = NSMapTable<UIImageView, UIImage>.weakToWeakObjects()

    private var visibleImages: [UIImageView] {
        guard let owner, owner.viewIfLoaded?.window != nil else { return [] }
        let views = (owner.reader as? ReaderPagedViewController)?.translationImageViews
            ?? (owner.reader as? ReaderWebtoonViewController)?.translationImageViews ?? []
        return views.filter { image in
            guard image.window != nil, !image.isHidden, !image.bounds.isEmpty else { return false }
            let rect = image.convert(image.bounds, to: owner.view)
            let visible = rect.intersection(owner.view.bounds)
            return !visible.isEmpty && visible.height >= min(rect.height, owner.view.bounds.height) * 0.25
        }
    }

    func settingsChanged() {
        stop()
        activeConfig = .current
        paused = false
        attempted.removeAllObjects()
        for view in visibleImages where view.translationOverlay?.config != activeConfig {
            view.translationOverlay?.removeFromSuperview()
        }
        schedule()
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        schedule()
    }

    @discardableResult
    private func displayPrepared(on view: UIImageView) -> Bool {
        guard let image = view.image, nextAttempt === image, let ready,
              view.translationOverlay == nil, activeConfig == PageTranslationConfig.current else { return false }
        attempted.setObject(image, forKey: view)
        _ = PageTranslationOverlay(imageView: view, blocks: ready.0, translations: ready.1, config: activeConfig)
        self.ready = nil
        return true
    }

    func schedule() {
        if ready != nil, canPrepare, let view = visibleImages.first(where: { $0.image === nextAttempt }) {
            displayPrepared(on: view)
        }
        if activeConfig.warmsUp && (used || PageTranslationConfig.configured) {
            warmup?.cancel()
            warmup = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 75_000_000) } catch { return }
                guard let self, self.canPrepare else { return }
                var images = self.visibleImages.compactMap(\.image)
                guard !images.isEmpty else { return }
                if let next = self.nextImage { images.append(next) }
                self.preparation.prepare(images, source: self.activeConfig.source)
            }
        }
        guard activeConfig.automaticallyTranslates, !paused else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            self?.translateVisible()
        }
    }

    private func translateVisible() {
        guard let owner, owner.presentedViewController == nil, UIApplication.shared.applicationState == .active,
              activeConfig.automaticallyTranslates, !paused else { return }
        let images = visibleImages
        if job != nil {
            guard automaticJob else { return }
            if prefetching, let automaticImage,
               nextImage === automaticImage || images.contains(where: { $0.image === automaticImage }) { return }
            if let automaticView, images.contains(automaticView), automaticView.image === automaticImage { return }
            cancel(retryOnReturn: true)
        }
        for view in images {
            guard let image = view.image, attempted.object(forKey: view) !== image else { continue }
            if let overlay = view.translationOverlay {
                if overlay.config == activeConfig { continue }
                overlay.removeFromSuperview()
            }
            attempted.setObject(image, forKey: view)
            if displayPrepared(on: view) { continue }
            start(view, image: image, config: activeConfig, automatic: true)
            return
        }
        guard activeConfig.translatesNext, !images.isEmpty, let next = nextImage,
              next !== nextAttempt, !images.contains(where: { $0.image === next }) else { return }
        nextAttempt = next
        ready = nil
        start(nil, image: next, config: activeConfig, automatic: true)
    }

    private let options: URLSessionConfiguration

    init(owner: ReaderViewController, options: URLSessionConfiguration = .ephemeral) {
        self.options = options
        self.owner = owner
    }

    lazy var button: UIBarButtonItem = {
        let item = UIBarButtonItem(
            image: UIImage(systemName: "character.bubble"),
            primaryAction: UIAction(title: NSLocalizedString("PAGE_TRANSLATION")) { [weak self] _ in
                self?.translateCurrentPage()
            }
        )
        item.accessibilityLabel = NSLocalizedString("PAGE_TRANSLATION")
        return item
    }()

    func translateCurrentPage() {
        if job != nil && !automaticJob {
            cancel()
            return
        }
        let imageView: UIImageView?
        if let paged = owner?.reader as? ReaderPagedViewController {
            imageView = paged.translationImageView
        } else {
            imageView = (owner?.reader as? ReaderWebtoonViewController)?.translationImageView
        }
        guard let imageView else {
            showError(PageTranslationError.image)
            return
        }
        if job != nil && automaticView === imageView {
            cancel()
            schedule()
            return
        }
        toggle(imageView)
    }

    func action(for imageView: UIImageView) -> UIAction {
        let visible = imageView.translationOverlay?.isHidden == false
        return UIAction(
            title: NSLocalizedString(visible ? "PAGE_TRANSLATION_ORIGINAL" : "PAGE_TRANSLATION"),
            image: UIImage(systemName: visible ? "eye" : "character.bubble")
        ) { [weak self, weak imageView] _ in
            guard let imageView else { return }
            self?.toggle(imageView)
        }
    }

    func cancel(retryOnReturn: Bool = false) {
        if retryOnReturn, let automaticView, attempted.object(forKey: automaticView) === automaticImage {
            attempted.removeObject(forKey: automaticView)
        }
        debounce?.cancel()
        debounce = nil
        job = nil
        previewOverlay?.removeFromSuperview()
        previewOverlay = nil
        prefetching = false
        automaticJob = false
        automaticView = nil
        automaticImage = nil
        progress?.remove()
    }

    func toggle(_ imageView: UIImageView) {
        guard let owner, let image = imageView.image else { return }
        (owner.reader as? ReaderWebtoonViewController)?.stopAutoScroll()
        let config = PageTranslationConfig.current
        if imageView.translationOverlay === previewOverlay, previewOverlay != nil {
            cancel()
            return
        }
        if let overlay = imageView.translationOverlay {
            if overlay.config == config {
                overlay.isHidden.toggle()
                return
            }
            overlay.removeFromSuperview()
        }
        if displayPrepared(on: imageView) || (prefetching && automaticImage === image) { return }
        cancel(retryOnReturn: true)
        attempted.setObject(image, forKey: imageView)
        start(imageView, image: image, config: config, automatic: false)
    }

    private func start(_ imageView: UIImageView?, image: UIImage, config: PageTranslationConfig, automatic: Bool) {
        guard let owner else { return }
        used = true
        let ahead = imageView == nil
        prefetching = ahead
        if automatic {
            automaticJob = true
            automaticView = imageView
            automaticImage = image
        }
        do {
            try config.validate()
        } catch {
            if automatic { paused = true }
            showError(error)
            return
        }

        let timing = PageTranslationTiming()
        let id = UUID()
        job = id
        if config.warmsUp && preparation.work(for: image, source: config.source) == nil {
            preparation.prepare([image], source: config.source)
        }
        let work = preparation.work(for: image, source: config.source)
        let view = PageTranslationProgress(
            image: image, config: config, options: options, timing: timing, prepared: work,
            preview: { [weak self, weak imageView] blocks, index, text in
                guard let self, self.job == id, blocks.indices.contains(index),
                      let target = imageView ?? self.visibleImages.first(where: { $0.image === image }),
                      target.image === image, target.window != nil else { return }
                if self.previewOverlay == nil {
                    self.previewOverlay = PageTranslationOverlay(
                        imageView: target, blocks: blocks,
                        translations: Array(repeating: "", count: blocks.count), config: config
                    )
                }
                self.previewOverlay?.reveal(text, at: index)
                if timing.first == nil {
                    self.previewOverlay?.layoutIfNeeded()
                    timing.revealed()
                }
            }, canSend: { [weak self, weak imageView] in
                guard let self, self.job == id, config == PageTranslationConfig.current else { return false }
                if ahead {
                    return self.canPrepare && config.translatesNext &&
                        (self.nextImage === image || self.visibleImages.contains { $0.image === image })
                }
                guard let imageView, imageView.image === image else { return false }
                if automatic && (!self.visibleImages.contains(imageView) || self.owner?.presentedViewController != nil
                    || UIApplication.shared.applicationState != .active) {
                    self.attempted.removeObject(forKey: imageView)
                    return false
                }
                return true
            }, finish: { [weak self, weak imageView] result in
                guard let self, self.job == id else { return }
                let partial = self.previewOverlay
                self.cancel()
                defer { self.schedule() }
                guard config == PageTranslationConfig.current else { return }
                if ahead {
                    switch result {
                        case .success(let value):
                            self.ready = value
                        case .failure(let error):
                            if let visible = self.visibleImages.first(where: { $0.image === image }), !(error is CancellationError) {
                                self.attempted.setObject(image, forKey: visible)
                                if (error as? PageTranslationError) != .empty {
                                    self.paused = true
                                    self.showError(error)
                                }
                            }
                    }
                    return
                }
                guard let imageView, imageView.image === image, imageView.window != nil else { return }
                switch result {
                    case .success(let (blocks, translations)):
                        self.paused = false
                        let overlay: PageTranslationOverlay
                        if let partial {
                            for (index, text) in translations.enumerated() { partial.reveal(text, at: index) }
                            imageView.addSubview(partial)
                            overlay = partial
                        } else {
                            overlay = PageTranslationOverlay(imageView: imageView, blocks: blocks, translations: translations, config: config)
                        }
                        overlay.layoutIfNeeded()
                        timing.displayed()
                    case .failure(let error):
                        if automatic && (error as? PageTranslationError) == .empty { return }
                        guard !(error is CancellationError) else { return }
                        if automatic {
                            guard self.visibleImages.contains(imageView) else { return }
                            self.paused = true
                        }
                        self.showError(error)
                }
            })
        let host = UIHostingController(rootView: view)
        if #available(iOS 16.0, *) { host.sizingOptions = .intrinsicContentSize }
        host.view.backgroundColor = .clear
        if ahead {
            host.view.alpha = 0
            host.view.isUserInteractionEnabled = false
        }
        host.view.translatesAutoresizingMaskIntoConstraints = false
        owner.add(child: host)
        progress = host
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: owner.view.safeAreaLayoutGuide.topAnchor, constant: 10),
            host.view.centerXAnchor.constraint(equalTo: owner.view.centerXAnchor),
            host.view.widthAnchor.constraint(lessThanOrEqualTo: owner.view.widthAnchor, constant: -20)
        ])
    }

    private func showError(_ error: Error) {
        if (error as? PageTranslationError) == .usage {
            owner?.presentAlert(title: NSLocalizedString("PAGE_TRANSLATION"), message: error.localizedDescription, actions: [
                UIAlertAction(title: NSLocalizedString("PAGE_TRANSLATION_MANAGE"), style: .default) { _ in
                    UIApplication.shared.open(ChatGPTPlan.usage)
                },
                UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel)
            ])
            return
        }
        owner?.presentAlert(title: NSLocalizedString("PAGE_TRANSLATION"), message: error.localizedDescription, actions: [
            UIAlertAction(title: NSLocalizedString("OK"), style: .cancel),
            UIAlertAction(title: NSLocalizedString("SETTINGS"), style: .default) { [weak self] _ in
                self?.owner?.openReaderSettings()
            }
        ])
    }
}
