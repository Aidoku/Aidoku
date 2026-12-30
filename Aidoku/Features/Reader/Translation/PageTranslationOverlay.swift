import AVFoundation
import UIKit

extension UIImageView {
    var translationOverlay: PageTranslationOverlay? {
        subviews.compactMap { $0 as? PageTranslationOverlay }.first
    }
}

final class PageTranslationOverlay: UIView {
    let config: PageTranslationConfig
    private weak var original: UIImage?
    private let blocks: [PageTextBlock]
    private let labels: [UILabel]

    init(imageView: UIImageView, blocks: [PageTextBlock], translations: [String], config: PageTranslationConfig) {
        self.config = config
        self.original = imageView.image
        self.blocks = blocks
        labels = translations.map { text in
            let label = UILabel()
            label.numberOfLines = 0
            label.textAlignment = .center
            label.text = text
            label.isHidden = text.isEmpty
            label.textColor = .black
            label.backgroundColor = .white
            label.layer.cornerRadius = 4
            label.clipsToBounds = true
            return label
        }
        super.init(frame: imageView.bounds)
        isUserInteractionEnabled = false
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        labels.forEach(addSubview)
        imageView.addSubview(self)
    }

    required init?(coder: NSCoder) { nil }

    func reveal(_ text: String, at index: Int) {
        guard labels.indices.contains(index) else { return }
        let label = labels[index]
        guard label.isHidden || label.text != text else { return }
        label.text = text
        label.isHidden = false
        label.frame = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let imageView = superview as? UIImageView, let original, original === imageView.image else {
            removeFromSuperview()
            return
        }
        guard !bounds.isEmpty else { return }
        let area = imageView.contentMode == .scaleAspectFit
            ? AVMakeRect(aspectRatio: original.size, insideRect: bounds) : bounds
        for (block, label) in zip(blocks, labels) where !label.isHidden {
            let box = block.rect.applying(.init(scaleX: area.width, y: area.height))
                .offsetBy(dx: area.minX, dy: area.minY)
            let frame = box.insetBy(dx: -2, dy: -2).intersection(area)
            guard frame != label.frame else { continue }
            label.frame = frame
            var low: CGFloat = 1
            var high = min(28, label.bounds.height)
            while high - low > 0.25 {
                let size = (low + high) / 2
                label.font = .systemFont(ofSize: size, weight: .medium)
                let fit = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                if fit.height <= label.bounds.height && fit.width <= label.bounds.width {
                    low = size
                } else {
                    high = size
                }
            }
            label.font = .systemFont(ofSize: low, weight: .medium)
        }
    }
}
