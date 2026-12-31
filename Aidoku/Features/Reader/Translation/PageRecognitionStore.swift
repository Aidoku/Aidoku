import CryptoKit
import UIKit

/// One active page analysis across foreground and speculative work. Awaiting the
/// previous operation also covers a Vision request still finishing after cancel.
actor PageRecognitionStore {
    static let shared = PageRecognitionStore()
    private let directory: URL
    private var generation = 0
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var writes = 0

    init(root: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]) {
        directory = root.appendingPathComponent("PageRecognition", isDirectory: true)
    }

    func recognize(
        _ image: UIImage, source: String, diskCache: Bool,
        analyze: @Sendable () async throws -> [PageTextBlock]
    ) async throws -> [PageTextBlock] {
        let epoch = generation
        let eligible = diskCache && !AppSettings.general.incognitoMode.get()
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            busy = true
        }
        defer {
            if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
        }
        try Task.checkCancellation()
        guard eligible, generation == epoch, !AppSettings.general.incognitoMode.get(),
              let key = Self.key(image, source: source) else { return try await analyze() }
        let url = directory.appendingPathComponent(key)
        try Task.checkCancellation()
        if let data = try? Data(contentsOf: url), data.count <= 262144,
           let blocks = try? JSONDecoder().decode([PageTextBlock].self, from: data), !blocks.isEmpty {
            return blocks
        }
        let result = try await analyze()
        try Task.checkCancellation()
        if generation == epoch, !AppSettings.general.incognitoMode.get(),
           let data = try? JSONEncoder().encode(result), data.count <= 262144 {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                if writes.isMultiple(of: 16) { try TranslationCache.trim(directory, capacity: 256) }
                writes += 1
            } catch {
                // Disk space and file protection must not prevent displaying a result.
            }
        }
        return result
    }

    // Hash the image provider without re-encoding the page as PNG or JPEG.
    // Skip oversized buffers so caching long strips doesn't introduce memory spikes.
    static func key(_ image: UIImage, source: String) -> String? {
        guard let cg = image.cgImage, cg.bytesPerRow > 0, cg.height <= 32 * 1024 * 1024 / cg.bytesPerRow,
              let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data), CFDataGetLength(data) > 0 else { return nil }
        let version = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let signature = "ocr1/\(version)/\(cg.width)/\(cg.height)/\(cg.bytesPerRow)/\(cg.bitsPerPixel)/" +
            "\(cg.bitmapInfo.rawValue)/\(image.imageOrientation.rawValue)/\(source)/"
        var digest = SHA256()
        digest.update(data: Data(signature.utf8))
        withExtendedLifetime(data) {
            digest.update(bufferPointer: UnsafeRawBufferPointer(start: bytes, count: CFDataGetLength(data)))
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func clear() throws {
        generation += 1
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        writes = 0
    }
}
