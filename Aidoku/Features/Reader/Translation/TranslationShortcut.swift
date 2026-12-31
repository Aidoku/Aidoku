import UIKit

@MainActor
final class TranslationShortcut {
    static let shared = TranslationShortcut()
    private let timeoutNanoseconds: UInt64

    init(timeoutNanoseconds: UInt64 = 180_000_000_000) {
        self.timeoutNanoseconds = timeoutNanoseconds
    }

    private var pending: [UUID: CheckedContinuation<String, Error>] = [:]

    static func url(name: String, prompt: String, id: UUID) throws -> URL {
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "x-callback-url"
        components.path = "/run-shortcut"
        let callback = "aidoku://translation/\(id.uuidString)/"
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: prompt),
            URLQueryItem(name: "x-success", value: callback + "success"),
            URLQueryItem(name: "x-cancel", value: callback + "cancel"),
            URLQueryItem(name: "x-error", value: callback + "error")
        ]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw PageTranslationError.shortcut }
        return url
    }

    func run(
        name: String,
        prompt: String,
        open: @escaping @MainActor (URL) async -> Bool = { await UIApplication.shared.open($0) }
    ) async throws -> String {
        let id = UUID()
        let url = try Self.url(name: name, prompt: prompt, id: id)
        let timeout = Task {
            try await Task.sleep(nanoseconds: timeoutNanoseconds)
            pending.removeValue(forKey: id)?.resume(throwing: PageTranslationError.shortcut)
        }
        defer { timeout.cancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                Task {
                    guard pending[id] != nil else { return }
                    if !(await open(url)) {
                        pending.removeValue(forKey: id)?.resume(throwing: PageTranslationError.shortcut)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in
                self.pending.removeValue(forKey: id)?.resume(throwing: CancellationError())
            }
        }
    }

    func handle(_ url: URL) {
        guard url.scheme == "aidoku", url.host == "translation", url.pathComponents.count == 3,
              let id = UUID(uuidString: url.pathComponents[1]), let continuation = pending.removeValue(forKey: id) else { return }
        if url.lastPathComponent == "cancel" {
            continuation.resume(throwing: CancellationError())
        } else if url.lastPathComponent == "success",
                  let result = url.queryParameters?["result"] {
            continuation.resume(returning: result)
        } else {
            continuation.resume(throwing: PageTranslationError.shortcut)
        }
    }
}
