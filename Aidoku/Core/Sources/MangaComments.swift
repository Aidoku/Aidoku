//
//  MangaComments.swift
//  Aidoku
//

import AidokuRunner
import Foundation

struct MangaComment: Decodable, Identifiable, Sendable {
    let id: String
    let author: String
    let text: String
    var date: String?
    var concealed: Bool?
    var replyCount: Int?
}

struct MangaCommentPage: Decodable, Sendable {
    let comments: [MangaComment]
    let hasMore: Bool
    var website: String?

    var websiteURL: URL? {
        guard let website, let url = URL(string: website),
              url.scheme == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

struct MangaCommentRequest: Encodable, Sendable {
    let mangaKey: String
    let page: Int
    let parentId: String?
}

// Built-in runners can provide comments directly. External sources opt in via
// their manifest and implement the versioned transport in docs/manga-comments.md.
protocol MangaCommentProvider: Sendable {
    func getMangaComments(_ request: MangaCommentRequest) async throws -> MangaCommentPage
}

extension AidokuRunner.Source {
    func supportsMangaComments() async -> Bool {
        if runner is MangaCommentProvider { return true }
        guard features.providesPageDescriptions, let url, url.isFileURL,
              let manifest = try? Data(contentsOf: url.appendingPathComponent("source.json")) else { return false }
        return MangaCommentBridge.isEnabled(in: manifest)
    }

    func getMangaComments(_ request: MangaCommentRequest) async throws -> MangaCommentPage {
        guard !request.mangaKey.isEmpty, request.page > 0 else { throw URLError(.badURL) }
        if let provider = runner as? MangaCommentProvider {
            return try await provider.getMangaComments(request)
        }
        guard await supportsMangaComments() else { throw SourceError.unimplemented }
        let page = try MangaCommentBridge.page(for: request)
        guard let json = try await getPageDescription(page: page) else { throw SourceError.missingResult }
        return try MangaCommentBridge.decode(json)
    }
}

// The pinned Runner has no custom export API. Keep the compatibility transport
// here so a future dedicated export can replace it without changing the UI.
enum MangaCommentBridge {
    private struct Manifest: Decodable {
        struct Config: Decodable {
            let mangaComments: String?
        }
        let config: Config?
    }

    static func isEnabled(in data: Data) -> Bool {
        let manifest = try? JSONDecoder().decode(Manifest.self, from: data)
        return manifest?.config?.mangaComments == "pageDescription.v1"
    }

    static func page(for request: MangaCommentRequest) throws -> AidokuRunner.Page {
        let data = try JSONEncoder().encode(request)
        guard let json = String(data: data, encoding: .utf8) else { throw SourceError.utf8Error }
        let text = "aidoku.mangaComments.v1\n" + json
        return AidokuRunner.Page(content: .text(text), hasDescription: true)
    }

    static func decode(_ json: String) throws -> MangaCommentPage {
        let result = try JSONDecoder().decode(MangaCommentPage.self, from: Data(json.utf8))
        guard result.comments.allSatisfy({ !$0.id.isEmpty && !$0.text.isEmpty && ($0.replyCount ?? 0) >= 0 })
        else { throw URLError(.cannotParseResponse) }
        return result
    }
}
