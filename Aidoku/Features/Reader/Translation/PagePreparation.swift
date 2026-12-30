import UIKit

/// Share already running OCR with a tap on the same image. Keep at most the
/// visible pages and the next loaded image, and never request a page download.
@MainActor
final class PagePreparation {
    typealias Work = Task<[PageTextBlock], Error>

    private final class Entry {
        weak var image: UIImage?
        let source: String
        let work: Work

        init(image: UIImage, source: String, diskCache: Bool, previous: Work?) {
            self.image = image
            self.source = source
            work = Task(priority: .utility) {
                if let previous { _ = await previous.result }
                try Task.checkCancellation()
                return try await PageTextRecognition.recognize(image, source: source, diskCache: diskCache)
            }
        }
    }

    private var entries: [Entry] = []

    func prepare(_ images: [UIImage], source: String, diskCache: Bool) {
        entries.removeAll { entry in
            if entry.source == source && images.contains(where: { $0 === entry.image }) { return false }
            entry.work.cancel()
            return true
        }
        var previous: Work?
        for image in images {
            if let existing = work(for: image, source: source) {
                previous = existing
            } else {
                let entry = Entry(image: image, source: source, diskCache: diskCache, previous: previous)
                entries.append(entry)
                previous = entry.work
            }
        }
    }

    func work(for image: UIImage, source: String) -> Work? {
        entries.first(where: { $0.image === image && $0.source == source })?.work
    }

    func retainOnly(_ images: [UIImage]) {
        entries.removeAll { entry in
            if images.contains(where: { $0 === entry.image }) { return false }
            entry.work.cancel()
            return true
        }
    }

    func reset() {
        for entry in entries { entry.work.cancel() }
        entries.removeAll()
    }
}
