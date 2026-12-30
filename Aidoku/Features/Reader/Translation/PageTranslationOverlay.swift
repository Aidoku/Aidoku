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
    private let labels: [DialogueLabel]

    init(imageView: UIImageView, blocks: [PageTextBlock], translations: [String], config: PageTranslationConfig) {
        self.config = config
        self.original = imageView.image
        self.blocks = blocks
        labels = translations.map { text in
            let label = DialogueLabel()
            label.numberOfLines = 0
            label.textAlignment = .center
            if config.target.hasPrefix("zh") || config.target == "ja" {
                label.lineBreakMode = .byCharWrapping
            }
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
        for label in labels {
            layer.addSublayer(label.maskLayer)
            addSubview(label)
        }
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
            let cjk = config.target.hasPrefix("zh") || config.target == "ja"
            let dialogue = block.style == .dialogue
            let padding: CGFloat = dialogue ? 2 : 0.5
            let cover = box.insetBy(dx: -padding, dy: -padding).intersection(area)
            let expanded = block.interior?.applying(.init(scaleX: area.width, y: area.height))
                .offsetBy(dx: area.minX, dy: area.minY).intersection(area)
            let vertical = dialogue && cjk && (!block.alternatives.isEmpty || box.height > box.width * 1.55)
            var frame = expanded ?? cover
            if vertical, !block.alternatives.isEmpty, let count = label.verticalCount {
                for candidate in block.alternatives {
                    let choice = candidate.applying(.init(scaleX: area.width, y: area.height))
                        .offsetBy(dx: area.minX, dy: area.minY).intersection(area)
                    if label.grid(choice.size, count).size > label.grid(frame.size, count).size { frame = choice }
                }
            }
            guard frame != label.frame || cover != label.maskLayer.frame else { continue }
            label.maskLayer.frame = cover
            label.maskLayer.isHidden = false
            label.frame = frame
            label.textAlignment = dialogue ? .center : .left
            let scale = max(1, area.width / 390)
            let limit: CGFloat
            switch block.style {
                case .dialogue: limit = vertical || expanded != nil ? 14 : 28
                case .reading: limit = 9
                case .paragraph: limit = 11.5
                case .heading: limit = 21
            }
            label.typeset(vertical: vertical, limit: limit * scale, heading: block.style == .heading)
        }
    }
}

/// Keep UILabel's original text for accessibility, selection of the visible
/// translation and streaming updates. Only draw short CJK dialogue in columns.
final class DialogueLabel: UILabel {
    let maskLayer: CALayer = {
        let layer = CALayer()
        layer.backgroundColor = UIColor.white.cgColor
        layer.cornerRadius = 2
        layer.isHidden = true
        layer.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
        return layer
    }()
    private(set) var columns = 0
    private var glyphs: [String] = []

    var verticalCount: Int? {
        guard let text, text.count <= 90, !text.contains(where: { $0.isASCII && $0.isLetter }) else { return nil }
        let count = Self.compact(text).count
        return count > 0 ? count : nil
    }

    private static func compact(_ text: String) -> String {
        text.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "……", with: "…")
            .replacingOccurrences(of: "！！", with: "‼︎")
            .replacingOccurrences(of: "！？", with: "⁉︎")
    }

    func grid(_ area: CGSize, _ length: Int) -> (size: CGFloat, columns: Int) {
        var best: CGFloat = 0
        var selected = 1
        let maxColumns = length <= 4 && area.height >= CGFloat(length) * 10 ? 1 : min(3, length)
        for count in 1...maxColumns {
            let rows = (length + count - 1) / count
            let size = min(area.width / CGFloat(count), area.height / CGFloat(rows))
            if size > best {
                best = size
                selected = count
            }
        }
        return (best, selected)
    }

    func typeset(vertical: Bool, limit: CGFloat, heading: Bool) {
        columns = 0
        glyphs.removeAll(keepingCapacity: true)
        defer { setNeedsDisplay() }
        if vertical, let text, let length = verticalCount {
            let characters = Self.compact(text)
            let forms: [Character: String] = ["…": "︙", "（": "︵", "）": "︶", "「": "﹁", "」": "﹂", "—": "︱"]
            glyphs = characters.map { forms[$0] ?? String($0) }
            let plan = grid(bounds.size, length)
            if plan.size >= 6 {
                columns = plan.columns
                font = .systemFont(ofSize: min(limit, plan.size), weight: .medium)
                return
            }
        }
        var low: CGFloat = 1
        var high = min(limit, bounds.height)
        let weight: UIFont.Weight = heading ? .bold : .medium
        while high - low > 0.2 {
            let size = (low + high) / 2
            font = .systemFont(ofSize: size, weight: weight)
            let fit = sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
            if fit.height <= bounds.height && fit.width <= bounds.width {
                low = size
            } else {
                high = size
            }
        }
        font = .systemFont(ofSize: low, weight: weight)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        guard columns > 0 else { return super.sizeThatFits(size) }
        let step = font.pointSize
        return CGSize(width: CGFloat(columns) * step, height: CGFloat((glyphs.count + columns - 1) / columns) * step)
    }

    override func drawText(in rect: CGRect) {
        guard columns > 0 else { return super.drawText(in: rect) }
        let attributes: [NSAttributedString.Key: Any] = [.font: font as UIFont, .foregroundColor: UIColor.black]
        let step = font.pointSize
        let rows = (glyphs.count + columns - 1) / columns
        let right = bounds.midX + CGFloat(columns - 1) * step / 2
        let top = bounds.midY - CGFloat(rows - 1) * step / 2
        for (index, glyph) in glyphs.enumerated() {
            let size = glyph.size(withAttributes: attributes)
            let x = right - CGFloat(index / rows) * step - size.width / 2
            let y = top + CGFloat(index % rows) * step - size.height / 2
            glyph.draw(at: CGPoint(x: x, y: y), withAttributes: attributes)
        }
    }
}
