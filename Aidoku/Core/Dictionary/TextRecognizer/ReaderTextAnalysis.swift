import UIKit
import Vision

/// The dictionary needs character boxes, while translation needs the complete
/// candidate string. Share Vision's observations before either postprocessing step.
@available(iOS 18.0, *)
actor ReaderTextAnalysis {
    static let shared = ReaderTextAnalysis()

    private final class Entry {
        weak var image: UIImage?
        let language: String?
        let task: Task<[RecognizedTextObservation], Error>

        init(image: UIImage, bitmap: CGImage, language: String?) {
            self.image = image
            self.language = language
            task = Task {
                try await ReaderTextAnalysis.read(bitmap, language: language)
            }
        }
    }

    private var recent: [Entry] = []

    func hasAnalysis(for image: UIImage, language: String?) -> Bool {
        recent.contains { $0.image === image && $0.language == language }
    }

    func observations(for image: UIImage, bitmap: CGImage, language: String?) async throws -> [RecognizedTextObservation] {
        try Task.checkCancellation()
        recent.removeAll { $0.image == nil }
        if let match = recent.first(where: { $0.image === image && $0.language == language }) {
            return try await match.task.value
        }
        let entry = Entry(image: image, bitmap: bitmap, language: language)
        if recent.count == 6 { recent.removeFirst() }
        recent.append(entry)
        do {
            return try await entry.task.value
        } catch {
            recent.removeAll { $0 === entry }
            throw error
        }
    }

    static func read(_ bitmap: CGImage, language: String?) async throws -> [RecognizedTextObservation] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        if let language {
            request.recognitionLanguages = [Locale.Language(identifier: language)]
        }
        request.automaticallyDetectsLanguage = language == nil
        request.usesLanguageCorrection = true
        return try await request.perform(on: bitmap)
    }
}
