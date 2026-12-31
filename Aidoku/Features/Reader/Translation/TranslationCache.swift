import CryptoKit
import Foundation

/// Store only complete translations. No source image, original text or credentials are written.
actor TranslationCache {
    static let shared = TranslationCache()
    private let folder: URL
    private let capacity: Int
    private var writes = 0

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0], capacity: Int = 256) {
        folder = directory.appendingPathComponent("PageTranslations", isDirectory: true)
        self.capacity = capacity
    }

    static func key(_ texts: [String], config: PageTranslationConfig) -> String {
        var parts = ["v1", config.provider.rawValue, config.source, config.target]
        switch config.provider {
            case .api, .gemini: parts += [config.remoteEndpoint, config.remoteModel]
            case .chatGPT: parts += [config.chatModel ?? "", config.effort ?? "default"]
            default: break
        }
        var digest = SHA256()
        for string in parts + texts {
            digest.update(data: Data("\(string.utf8.count):\(string)".utf8))
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func lookup(_ texts: [String], config: PageTranslationConfig) -> [String]? {
        guard config.caches, !AppSettings.general.incognitoMode.get() else { return nil }
        let file = folder.appendingPathComponent(Self.key(texts, config: config))
        guard let data = try? Data(contentsOf: file),
              let values = try? JSONDecoder().decode([String].self, from: data),
              values.count == texts.count, values.allSatisfy({ !$0.isEmpty && $0.count <= 4096 }) else { return nil }
        return values
    }

    func store(_ values: [String], texts: [String], config: PageTranslationConfig) {
        guard config.caches, !AppSettings.general.incognitoMode.get(), !Task.isCancelled,
              values.count == texts.count, values.allSatisfy({ !$0.isEmpty && $0.count <= 4096 }),
              let data = try? JSONEncoder().encode(values), data.count <= 131072 else { return }
        let manager = FileManager.default
        let file = folder.appendingPathComponent(Self.key(texts, config: config))
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            defer { writes += 1 }
            if writes.isMultiple(of: 16) { try Self.trim(folder, capacity: capacity) }
        } catch {
            // A full disk or a locked device must never turn a valid translation into a failure.
        }
    }

    static func trim(_ folder: URL, capacity: Int) throws {
        let manager = FileManager.default
        let files = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        guard files.count > capacity else { return }
        let dates = files.map { url in
            (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        for entry in dates.sorted(by: { $0.1 > $1.1 }).dropFirst(capacity) {
            try? manager.removeItem(at: entry.0)
        }
    }

    func clear() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        writes = 0
    }
}
