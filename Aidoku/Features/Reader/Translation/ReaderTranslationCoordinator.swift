import SwiftUI
import UIKit

@MainActor
final class ReaderTranslationCoordinator {
    private weak var owner: ReaderViewController?
    private weak var progress: UIViewController?
    private var job: UUID?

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
        if job != nil {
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

    func cancel() {
        job = nil
        progress?.remove()
    }

    func toggle(_ imageView: UIImageView) {
        cancel()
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
        do {
            try config.validate()
        } catch {
            showError(error)
            return
        }

        let id = UUID()
        job = id
        let view = PageTranslationProgress(image: image, config: config, options: options) { [weak self, weak imageView] result in
            guard let self, self.job == id else { return }
            self.cancel()
            guard let imageView, imageView.image === image, imageView.window != nil,
                  config == PageTranslationConfig.current else { return }
            switch result {
                case .success(let (blocks, translations)):
                    _ = PageTranslationOverlay(imageView: imageView, blocks: blocks, translations: translations, config: config)
                case .failure(let error):
                    if !(error is CancellationError) { self.showError(error) }
            }
        }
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
        owner?.presentAlert(title: NSLocalizedString("PAGE_TRANSLATION"), message: error.localizedDescription, actions: [
            UIAlertAction(title: NSLocalizedString("OK"), style: .cancel),
            UIAlertAction(title: NSLocalizedString("SETTINGS"), style: .default) { [weak self] _ in
                self?.owner?.openReaderSettings()
            }
        ])
    }
}
