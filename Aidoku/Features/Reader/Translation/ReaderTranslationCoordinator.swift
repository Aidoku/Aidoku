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
        cancel()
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

    func schedule() {
        guard activeConfig.automaticallyTranslates, !paused else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 450_000_000) } catch { return }
            self?.translateVisible()
        }
    }

    private func translateVisible() {
        guard let owner, owner.presentedViewController == nil, UIApplication.shared.applicationState == .active,
              activeConfig.automaticallyTranslates, !paused else { return }
        let images = visibleImages
        if job != nil {
            guard automaticJob else { return }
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
            start(view, image: image, config: activeConfig, automatic: true)
            return
        }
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
        automaticJob = false
        automaticView = nil
        automaticImage = nil
        progress?.remove()
    }

    func toggle(_ imageView: UIImageView) {
        guard let owner, let image = imageView.image else { return }
        (owner.reader as? ReaderWebtoonViewController)?.stopAutoScroll()
        let config = PageTranslationConfig.current
        if let overlay = imageView.translationOverlay {
            if overlay.config == config {
                overlay.isHidden.toggle()
                return
            }
            overlay.removeFromSuperview()
        }
        cancel(retryOnReturn: true)
        attempted.setObject(image, forKey: imageView)
        start(imageView, image: image, config: config, automatic: false)
    }

    private func start(_ imageView: UIImageView, image: UIImage, config: PageTranslationConfig, automatic: Bool) {
        guard let owner else { return }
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

        let id = UUID()
        job = id
        let view = PageTranslationProgress(image: image, config: config, options: options, canSend: { [weak self, weak imageView] in
            guard let self, self.job == id, let imageView, imageView.image === image else { return false }
            if automatic && (!self.visibleImages.contains(imageView) || self.owner?.presentedViewController != nil
                || UIApplication.shared.applicationState != .active) {
                self.attempted.removeObject(forKey: imageView)
                return false
            }
            return true
        }, finish: { [weak self, weak imageView] result in
            guard let self, self.job == id else { return }
            self.cancel()
            defer { self.schedule() }
            guard let imageView, imageView.image === image, imageView.window != nil,
                  config == PageTranslationConfig.current else { return }
            switch result {
                case .success(let (blocks, translations)):
                    self.paused = false
                    _ = PageTranslationOverlay(imageView: imageView, blocks: blocks, translations: translations, config: config)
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
