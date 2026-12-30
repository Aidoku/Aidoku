//
//  MangaCommentsTests.swift
//  AidokuTests
//

@testable import Aidoku
import AidokuRunner
import Foundation
import Testing

struct MangaCommentsTests {
    @Test func requiresOptInAndKnownVersion() async throws {
        let source = AidokuRunner.Source.test(runner: TestableSourceRunner())
        #expect(await !source.supportsMangaComments())
        await #expect(throws: SourceError.unimplemented) {
            try await source.getMangaComments(.init(mangaKey: "x", page: 1, parentId: nil))
        }
        for text in ["{}", "invalid", #"{"config":{"mangaComments":true}}"#, #"{"config":{"mangaComments":"pageDescription.v2"}}"#] {
            #expect(!MangaCommentBridge.isEnabled(in: Data(text.utf8)))
        }
        let manifest = #"{"config":{"mangaComments":"pageDescription.v1"}}"#
        #expect(MangaCommentBridge.isEnabled(in: Data(manifest.utf8)))
    }

    @Test func encodesReplyAndUnusualMangaKeys() throws {
        let key = "a/b?name=\"雪\"\n"
        let page = try MangaCommentBridge.page(for: .init(mangaKey: key, page: 3, parentId: "42"))
        guard case .text(let text) = page.content else {
            Issue.record("Expected a text request")
            return
        }
        let parts = text.split(separator: "\n", maxSplits: 1)
        #expect(parts.first == "aidoku.mangaComments.v1")
        let data = try #require(parts.last?.data(using: .utf8))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["mangaKey"] as? String == key)
        #expect(json["page"] as? Int == 3)
        #expect(json["parentId"] as? String == "42")
    }

    @Test func decodesCommentsAndRestrictsWebsiteLinks() throws {
        let json = """
        {"comments":[{"id":"a","author":"A","text":"example","replyCount":2,"concealed":true}],
         "hasMore":true,"website":"https://example.org/discussion"}
        """
        let page = try MangaCommentBridge.decode(json)
        #expect(page.comments.first?.replyCount == 2)
        #expect(page.comments.first?.concealed == true)
        #expect(page.websiteURL?.host == "example.org")
        for url in ["javascript:alert(1)", "file:///file", "https://user@host", "aidoku://open"] {
            #expect(try MangaCommentBridge.decode(json.replacingOccurrences(of: "https://example.org/discussion", with: url)).websiteURL == nil)
        }
    }

    @Test func distinguishesInvalidResponseFromEmptyPage() throws {
        #expect(try MangaCommentBridge.decode(#"{"comments":[],"hasMore":false}"#).comments.isEmpty)
        #expect(throws: DecodingError.self) { try MangaCommentBridge.decode("<html>login</html>") }
        #expect(throws: URLError.self) {
            try MangaCommentBridge.decode(#"{"comments":[{"id":"","author":"A","text":"hello"}],"hasMore":false}"#)
        }
    }

    @Test func requiresBothManifestAndExport() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manifest = directory.appendingPathComponent("source.json")
        func makeSource(_ runner: any AidokuRunner.Runner) -> AidokuRunner.Source {
            .init(url: directory, key: "test.example", name: "Example", version: 1, contentRating: .safe, runner: runner)
        }
        let source = makeSource(DescriptionRunner())
        let request = MangaCommentRequest(mangaKey: "book", page: 1, parentId: nil)
        try Data("{}".utf8).write(to: manifest)
        #expect(await !source.supportsMangaComments())
        await #expect(throws: SourceError.unimplemented) { try await source.getMangaComments(request) }
        try Data(#"{"config":{"mangaComments":"pageDescription.v1"}}"#.utf8).write(to: manifest)
        let missingExport = makeSource(TestableSourceRunner())
        #expect(await !missingExport.supportsMangaComments())
        #expect(await source.supportsMangaComments())
        let result = try await source.getMangaComments(request)
        #expect(result.comments.first?.text == "Hello")
        let description = try await source.getPageDescription(page: .init(content: .text("chapter"), hasDescription: true))
        #expect(description == "Regular description")
    }

    @MainActor
    @Test func retriesWithoutLosingCommentsAndStopsOnDuplicatePages() async {
        var fail = true
        let first = MangaComment(id: "1", author: "a", text: "first")
        let second = MangaComment(id: "2", author: "b", text: "second")
        let model = MangaCommentsView.ViewModel { page in
            if page == 2 && fail {
                fail = false
                throw URLError(.timedOut)
            }
            return MangaCommentPage(comments: page == 1 ? [first] : [first, second], hasMore: true)
        }
        await model.load(page: 1)
        await model.load(page: 2)
        #expect(model.failedPage == 2)
        #expect(model.comments.map(\.id) == ["1"])
        await model.load(page: 2)
        #expect(model.failedPage == nil)
        #expect(model.nextPage == 3)
        await model.load(page: 3)
        #expect(model.nextPage == nil)
        #expect(model.comments.map(\.id) == ["1", "2"])
        await model.load(page: 1)
        #expect(model.comments.map(\.id) == ["1"])
    }
}

private struct DescriptionRunner: AidokuRunner.Runner {
    let features = SourceFeatures(providesPageDescriptions: true)

    func getPageDescription(page: AidokuRunner.Page) async throws -> String? {
        guard case .text(let text) = page.content, text.hasPrefix("aidoku.mangaComments.v1\n") else {
            return "Regular description"
        }
        return #"{"comments":[{"id":"1","author":"A","text":"Hello"}],"hasMore":false}"#
    }

    func getSearchMangaList(query: String?, page: Int, filters: [AidokuRunner.FilterValue]) async throws -> AidokuRunner.MangaPageResult {
        .init(entries: [], hasNextPage: false)
    }

    func getMangaUpdate(manga: AidokuRunner.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> AidokuRunner.Manga {
        manga
    }

    func getPageList(manga: AidokuRunner.Manga, chapter: AidokuRunner.Chapter) async throws -> [AidokuRunner.Page] {
        []
    }
}
