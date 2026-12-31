import Foundation

typealias TranslationUpdate = @MainActor @Sendable (Int, String) -> Void

/// Only emit a preview once a complete key/value pair has arrived. Decode the
/// pair as JSON so escaped quotes, Unicode and punctuation do not split bubbles.
struct TranslationStream {
    private struct Event: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { let content: String? }
            let delta: Delta?
        }
        let type: String?
        let delta: String?
        let choices: [Choice]?
    }

    private(set) var output = ""
    private(set) var complete = false
    private var pair = Data()
    private var started = false
    private var escaped = false
    private var quoted = false
    private var seen: Set<Int> = []

    mutating func consume(_ line: String, chatCompletions: Bool = false) throws -> [(Int, String)] {
        guard !complete, line.hasPrefix("data:") else { return [] }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if chatCompletions && payload == "[DONE]" {
            complete = true
            return []
        }
        guard let event = try? JSONDecoder().decode(Event.self, from: Data(payload.utf8)) else {
            throw PageTranslationError.response
        }
        if chatCompletions {
            guard let choices = event.choices else { throw PageTranslationError.response }
            return try append(choices.first?.delta?.content ?? "")
        }
        switch event.type {
            case "response.output_text.delta": return try append(event.delta ?? "")
            case "response.completed": complete = true
            case "response.incomplete", "response.failed", "error": throw PageTranslationError.response
            default: break
        }
        return []
    }

    private mutating func append(_ text: String) throws -> [(Int, String)] {
        guard output.utf8.count + text.utf8.count <= 2_097_152 else { throw PageTranslationError.response }
        output += text
        var updates: [(Int, String)] = []
        for byte in text.utf8 {
            if !started {
                if byte == 123 { started = true }
                continue
            }
            if !quoted && (byte == 44 || byte == 125) {
                let item = Data([123]) + pair + Data([125])
                pair.removeAll(keepingCapacity: true)
                if byte == 125 { started = false }
                guard let entry = try? JSONDecoder().decode([String: String].self, from: item),
                      entry.count == 1, let (key, value) = entry.first, let index = Int(key),
                      index >= 0, String(index) == key, seen.insert(index).inserted else {
                    throw PageTranslationError.response
                }
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty, clean.count <= 4096 else { throw PageTranslationError.response }
                updates.append((index, clean))
            } else {
                pair.append(byte)
                if escaped { escaped = false } else if byte == 92 && quoted { escaped = true } else if byte == 34 { quoted.toggle() }
            }
        }
        return updates
    }

    static func read(
        session: URLSession, request: URLRequest, chatCompletions: Bool, update: TranslationUpdate?
    ) async throws -> String {
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if chatCompletions { throw PageTranslationService.HTTPError(status: status) }
            if status == 429 { throw PageTranslationError.usage }
            var body = Data()
            for try await byte in bytes.prefix(16384) { body.append(byte) }
            throw ChatGPTRequestError(request: request, status: status, data: body)
        }
        if chatCompletions && response.mimeType == "application/json" {
            var body = Data()
            for try await byte in bytes.prefix(2_097_152) { body.append(byte) }
            return try PageTranslationService.content(body, status: status)
        }
        var stream = TranslationStream()
        for try await line in bytes.lines {
            try Task.checkCancellation()
            for (index, value) in try stream.consume(line, chatCompletions: chatCompletions) {
                await update?(index, value)
            }
            if stream.complete { return stream.output }
        }
        throw PageTranslationError.response
    }
}
