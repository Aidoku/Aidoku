//
//  SumidokuTests.swift
//  Aidoku
//

import AidokuRunner
import Foundation
import Testing

@testable import Aidoku

@Suite struct SumidokuTests {
    @Test func testCustomSourceConfigRoundTrip() throws {
        let config = CustomSourceConfig.sumidoku(.init(
            key: "sumidoku.my-server",
            name: "My Server",
            server: "http://127.0.0.1:3000"
        ))
        let decoded = try CustomSourceConfig(from: config.encode())

        guard case let .sumidoku(values) = decoded else {
            Issue.record("Expected sumidoku config")
            return
        }
        #expect(values.key == "sumidoku.my-server")
        #expect(values.name == "My Server")
        #expect(values.server == "http://127.0.0.1:3000")
    }

    @Test func testLibraryPageDecoding() throws {
        let json = """
            {
              "entries": [
                {
                  "id": 42,
                  "sourceId": 3,
                  "key": "manga-key",
                  "title": "Test Manga",
                  "artists": ["Artist"],
                  "authors": ["Author"],
                  "description": "Description",
                  "url": "https://example.com/manga/1",
                  "tags": ["Action"],
                  "status": "Ongoing",
                  "content_rating": "Suggestive",
                  "viewer": "Webtoon",
                  "update_strategy": "Always",
                  "next_update_time": 1700000000,
                  "chapterCount": 12,
                  "inLibrary": true,
                  "inLibraryAt": 1699999999,
                  "unreadCount": 5
                }
              ],
              "hasNextPage": true
            }
            """
        let page = try JSONDecoder().decode(SumidokuLibraryPage.self, from: Data(json.utf8))
        #expect(page.hasNextPage)
        #expect(page.entries.count == 1)

        let baseUrl = URL(string: "http://127.0.0.1:3000/")!
        let manga = page.entries[0].intoManga(sourceKey: "sumidoku.test", baseUrl: baseUrl)
        #expect(manga.key == "42")
        #expect(manga.title == "Test Manga")
        #expect(manga.cover == "http://127.0.0.1:3000/api/v1/manga/42/cover")
        #expect(manga.url?.absoluteString == "http://127.0.0.1:3000/manga/42")
        #expect(manga.authors == ["Author"])
        #expect(manga.status == .ongoing)
        #expect(manga.contentRating == .suggestive)
        #expect(manga.viewer == .webtoon)
        #expect(manga.nextUpdateTime == 1700000000)
    }

    @Test func testChapterDecoding() throws {
        let json = """
            [
              {
                "id": 1001,
                "key": "chapter-key",
                "title": "Chapter 1",
                "chapter_number": 1.5,
                "volume_number": 1,
                "date_uploaded": 1700000000,
                "scanlators": ["Group"],
                "url": "https://example.com/ch/1",
                "language": "en",
                "thumbnail": null,
                "locked": false,
                "trashed": false,
                "pageCount": 20,
                "lastPageRead": 4,
                "isRead": false,
                "isBookmarked": false,
                "lastReadAt": 1700000100
              }
            ]
            """
        let chapters = try JSONDecoder().decode([SumidokuChapter].self, from: Data(json.utf8))
        let baseUrl = URL(string: "http://127.0.0.1:3000/")!
        let chapter = chapters[0].intoChapter(baseUrl: baseUrl)
        #expect(chapter.key == "1001")
        #expect(chapter.title == "Chapter 1")
        #expect(chapter.chapterNumber == 1.5)
        #expect(chapter.volumeNumber == 1)
        #expect(chapter.dateUploaded == Date(timeIntervalSince1970: 1700000000))
        #expect(chapter.scanlators == ["Group"])
        #expect(chapter.url?.absoluteString == "http://127.0.0.1:3000/reader/1001")
    }

    @Test func testPageContentDecoding() throws {
        let json = """
            [
              {
                "content": {"Url": ["https://cdn.example.com/1.jpg", {"Referer": "https://example.com"}]},
                "thumbnail": null,
                "hasDescription": false,
                "description": null,
                "index": 0,
                "cacheRevision": 1
              },
              {
                "content": {"Url": ["/api/v1/chapter/10/page/1", null]},
                "thumbnail": null,
                "hasDescription": false,
                "description": null,
                "index": 1,
                "cacheRevision": 1
              },
              {
                "content": {"Text": "Hello world"},
                "thumbnail": null,
                "hasDescription": false,
                "description": null,
                "index": 2,
                "cacheRevision": 1
              },
              {
                "content": {"Local": "001.jpg"},
                "thumbnail": null,
                "hasDescription": false,
                "description": null,
                "index": 3,
                "cacheRevision": 1
              },
              {
                "content": {"Downloaded": "001.jpg"},
                "thumbnail": null,
                "hasDescription": false,
                "description": null,
                "index": 4,
                "cacheRevision": 1
              }
            ]
            """
        let pages = try JSONDecoder().decode([SumidokuPage].self, from: Data(json.utf8))
        let baseUrl = URL(string: "http://127.0.0.1:3000/")!
        let converted = pages.compactMap { $0.intoPage(baseUrl: baseUrl, chapterId: 10) }
        #expect(converted.count == 5)

        guard case let .url(url0, context0) = converted[0].content else {
            Issue.record("Expected URL page")
            return
        }
        #expect(url0.absoluteString == "https://cdn.example.com/1.jpg")
        #expect(context0 == ["Referer": "https://example.com"])

        guard case let .url(url1, _) = converted[1].content else {
            Issue.record("Expected relative URL page")
            return
        }
        #expect(url1.absoluteString == "http://127.0.0.1:3000/api/v1/chapter/10/page/1")

        guard case let .text(text2) = converted[2].content else {
            Issue.record("Expected text page")
            return
        }
        #expect(text2 == "Hello world")

        for index in [3, 4] {
            guard case let .url(url, _) = converted[index].content else {
                Issue.record("Expected server-backed URL page")
                return
            }
            #expect(url.absoluteString == "http://127.0.0.1:3000/api/v1/chapter/10/page/\(index)")
        }
    }

    @Test func testChapterDecodingWithoutLocked() throws {
        let json = """
            [
              {"id": 1, "title": "Extra", "chapter_number": null},
              {"id": 2, "title": "Chapter 2", "chapter_number": 2}
            ]
            """
        let chapters = try JSONDecoder().decode([SumidokuChapter].self, from: Data(json.utf8))
        #expect(chapters.count == 2)
        let chapter = chapters[0].intoChapter(baseUrl: URL(string: "http://127.0.0.1:3000/")!)
        #expect(chapter.locked == false)
    }

    @Test func testSubPathUrlResolution() throws {
        let baseUrl = URL(string: "https://example.com/sumidoku/")!
        #expect(
            URL(sumidokuPath: "/api/v1/chapter/10/page/1", relativeTo: baseUrl)?.absoluteString
                == "https://example.com/sumidoku/api/v1/chapter/10/page/1"
        )
        #expect(
            URL(sumidokuPath: "api/v1/manga/1/cover", relativeTo: baseUrl)?.absoluteString
                == "https://example.com/sumidoku/api/v1/manga/1/cover"
        )
        #expect(
            URL(sumidokuPath: "https://cdn.example.com/1.jpg", relativeTo: baseUrl)?.absoluteString
                == "https://cdn.example.com/1.jpg"
        )
        #expect(
            URL(sumidokuPath: "//cdn.example.com/1.jpg", relativeTo: baseUrl)?.absoluteString
                == "https://cdn.example.com/1.jpg"
        )
    }
}
