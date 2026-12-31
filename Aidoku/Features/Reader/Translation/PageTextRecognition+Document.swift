import CoreGraphics

extension PageTextRecognition {
    /// Detect a column of prose before grouping by proximity. Vision boxes can
    /// overlap across baselines, so use center spacing to find paragraph breaks.
    static func document(_ lines: [PageTextBlock], width: CGFloat) -> [PageTextBlock]? {
        guard lines.count >= 8 else { return nil }
        let wide = lines.filter { $0.rect.width > max(width * 0.25, 4 * $0.rect.height) }
        guard wide.count >= 6, wide.count * 2 >= lines.count,
              lines.allSatisfy({ $0.rect.width > $0.rect.height }) else { return nil }
        let left = wide.map(\.rect.minX).sorted()[wide.count / 2]
        let height = wide.map(\.rect.height).sorted()[wide.count / 2]
        guard wide.filter({ abs($0.rect.minX - left) < height }).count * 4 >= wide.count * 3 else { return nil }
        let sorted = lines.sorted { $0.rect.midY < $1.rect.midY }
        var result: [PageTextBlock] = []
        var last: PageTextBlock?
        for (index, line) in sorted.enumerated() {
            let box = line.rect
            let style: PageTextBlock.Style
            if box.height > height * 1.25 {
                style = .heading
            } else if box.width < height * 3, index + 1 < sorted.count,
                      sorted[index + 1].rect.height > height * 1.25,
                      sorted[index + 1].rect.minY - box.maxY < height * 0.5 {
                style = .reading
            } else {
                style = .paragraph
            }
            if style == .paragraph, result.last?.style == .paragraph, let previous = last?.rect,
               abs(previous.minX - box.minX) < height, box.midY - previous.midY < height * 1.2,
               box.midY - previous.midY > height * 0.35, let prior = result.popLast() {
                result.append(.init(text: prior.text + " " + line.text, rect: prior.rect.union(box), style: style))
            } else {
                result.append(.init(text: line.text, rect: box, style: style))
            }
            last = line
        }
        return result
    }
}
