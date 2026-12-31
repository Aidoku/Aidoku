import CoreGraphics
import Foundation

/// Find enclosed light backgrounds on a small grayscale copy. Intersect the row
/// and column spans of each background to measure ink without the bubble border.
enum PageBubbleRegions {
    struct Region {
        let bounds: CGRect
        let ink: CGRect
        let interior: CGRect
        let sparse: Bool
        let alternatives: [CGRect]
    }

    static func detect(in bitmap: CGImage, includingSparse: Bool = false) -> [Region] {
        let scale = min(1, 720 / CGFloat(bitmap.width), 1200 / CGFloat(bitmap.height))
        let width = Int(CGFloat(bitmap.width) * scale)
        let height = Int(CGFloat(bitmap.height) * scale)
        guard width > 24, height > 24,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let data = context.data else { return [] }
        context.interpolationQuality = .medium
        context.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let transform = CGAffineTransform(scaleX: CGFloat(bitmap.width) / CGFloat(width), y: CGFloat(bitmap.height) / CGFloat(height))
        var regions: [Region] = []
        var queue = [Int]()
        var left = [Int](repeating: width, count: height)
        var right = [Int](repeating: -1, count: height)
        var top = [Int](repeating: height, count: width)
        var bottom = [Int](repeating: -1, count: width)
        // Use 200 as visited white. It is neither background (>225) nor ink (<140).
        defer { withExtendedLifetime(context) {} }
        for start in 0..<(width * height) where pixels[start] > 225 {
            if Task.isCancelled { break }
            queue.removeAll(keepingCapacity: true)
            queue.append(start)
            pixels[start] = 200
            var x0 = width, x1 = 0, y0 = height, y1 = 0
            var cursor = 0
            while cursor < queue.count {
                let index = queue[cursor]
                cursor += 1
                let x = index % width, y = index / width
                x0 = min(x0, x)
                x1 = max(x1, x)
                y0 = min(y0, y)
                y1 = max(y1, y)
                if x > 0 && pixels[index - 1] > 225 {
                    pixels[index - 1] = 200
                    queue.append(index - 1)
                }
                if x + 1 < width && pixels[index + 1] > 225 {
                    pixels[index + 1] = 200
                    queue.append(index + 1)
                }
                if y > 0 && pixels[index - width] > 225 {
                    pixels[index - width] = 200
                    queue.append(index - width)
                }
                if y + 1 < height && pixels[index + width] > 225 {
                    pixels[index + width] = 200
                    queue.append(index + width)
                }
            }
            let w = x1 - x0 + 1, h = y1 - y0 + 1
            guard w >= 18, h >= 18, w < width * 2 / 3, h < height * 2 / 3,
                  queue.count > w * h * 42 / 100, w * h < width * height / 6 else { continue }
            for y in y0...y1 {
                left[y] = width
                right[y] = -1
            }
            for x in x0...x1 {
                top[x] = height
                bottom[x] = -1
            }
            for index in queue {
                let x = index % width, y = index / width
                left[y] = min(left[y], x)
                right[y] = max(right[y], x)
                top[x] = min(top[x], y)
                bottom[x] = max(bottom[x], y)
            }
            var minX = width, minY = height, maxX = 0, maxY = 0, count = 0
            for y in y0...y1 where right[y] > left[y] + 4 {
                for x in (left[y] + 2)...(right[y] - 2) where y >= top[x] + 2 && y <= bottom[x] - 2 && pixels[y * width + x] < 140 {
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                    count += 1
                }
            }
            let inkWidth = maxX - minX + 1, inkHeight = maxY - minY + 1
            let sparse = count < max(36, w * h / 30)
            guard inkWidth >= 7, inkHeight >= 7, count >= 12, includingSparse || !sparse,
                  count * 10 > inkWidth * inkHeight, count * 2 < inkWidth * inkHeight else { continue }
            let bounds = CGRect(x: x0, y: y0, width: w, height: h).applying(transform)
            let ink = CGRect(x: minX, y: minY, width: inkWidth, height: inkHeight).applying(transform)
            // Intersect contour spans so the usable rectangle stays inside curved edges.
            // Try several heights: using the tips of an oval leaves too little width.
            var interior = ink
            for percent in stride(from: 5, through: 25, by: 4) {
                let margin = max(2, h * percent / 100)
                let rows = min(minY, y0 + margin)...max(maxY, y1 - margin)
                guard let start = left[rows].max(), let end = right[rows].min(),
                      start + 2 <= minX, end - 2 >= maxX else { continue }
                var low = start + 2, high = end - 2
                for x in low...high where top[x] + 2 > rows.lowerBound || bottom[x] - 2 < rows.upperBound {
                    if x >= minX {
                        high = x - 1
                        break
                    }
                    low = x + 1
                }
                guard high >= maxX else { continue }
                let columns = low...high
                let candidate = CGRect(x: columns.lowerBound, y: rows.lowerBound,
                                       width: columns.count, height: rows.count).applying(transform)
                if candidate.width * candidate.height > interior.width * interior.height { interior = candidate }
            }
            // For tall balloons the first and last glyphs can reach the tips.
            // Mask those separately and use the widest safe middle for columns.
            var alternatives: [CGRect] = []
            if h > w * 3 / 2 && inkHeight > inkWidth {
                for percent in stride(from: 4, through: 30, by: 2) {
                    let margin = h * percent / 100
                    let rows = (y0 + margin)...(y1 - margin)
                    guard let start = left[rows].max(), let end = right[rows].min(), end > start + 4 else { continue }
                    let candidate = CGRect(x: start, y: rows.lowerBound, width: end - start + 1, height: rows.count)
                        .applying(transform)
                    guard candidate.contains(CGPoint(x: ink.midX, y: ink.midY)) else { continue }
                    alternatives.append(candidate)
                }
            }
            regions.append(Region(bounds: bounds, ink: ink, interior: interior, sparse: sparse, alternatives: alternatives))
        }
        return regions
    }
}
