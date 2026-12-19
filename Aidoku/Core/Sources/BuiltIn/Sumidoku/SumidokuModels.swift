//
//  SumidokuModels.swift
//  Aidoku
//

import AidokuRunner
import Foundation

struct SumidokuAuthStatus: Decodable, Sendable {
    let enabled: Bool
    let username: String?
}

struct SumidokuLoginResponse: Decodable, Sendable {
    let token: String
    let expiresAt: Int
}

struct SumidokuCategory: Decodable, Sendable {
    let id: Int
    let name: String
    let mangaCount: Int
}

struct SumidokuSource: Decodable, Sendable {
    let id: Int
    let name: String
    let enabled: Bool
}

struct SumidokuSourceCount: Decodable, Sendable {
    let sourceId: Int
    let mangaCount: Int

    enum CodingKeys: String, CodingKey {
        case sourceId
        case mangaCount = "count"
    }
}

struct SumidokuLibraryPage: Decodable, Sendable {
    let entries: [SumidokuManga]
    let hasNextPage: Bool
}

// Server-native fields use camelCase, while the embedded SourceManga/SourceChapter
// fields keep Aidoku's snake_case keys, so explicit CodingKeys are required.
struct SumidokuManga: Decodable, Sendable {
    let id: Int
    let sourceId: Int?
    let title: String
    let cover: String?
    let artists: [String]?
    let authors: [String]?
    let description: String?
    let url: String?
    let tags: [String]?
    let status: String?
    let contentRating: String?
    let viewer: String?
    let updateStrategy: String?
    let nextUpdateTime: Int?
    let chapterCount: Int?
    let inLibrary: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case sourceId
        case title
        case cover
        case artists
        case authors
        case description
        case url
        case tags
        case status
        case contentRating = "content_rating"
        case viewer
        case updateStrategy = "update_strategy"
        case nextUpdateTime = "next_update_time"
        case chapterCount
        case inLibrary
    }

    func intoManga(sourceKey: String, baseUrl: URL) -> AidokuRunner.Manga {
        let status: AidokuRunner.PublishingStatus = switch status {
            case "Ongoing": .ongoing
            case "Completed": .completed
            case "Cancelled": .cancelled
            case "Hiatus": .hiatus
            default: .unknown
        }
        let contentRating: AidokuRunner.ContentRating = switch contentRating {
            case "Safe": .safe
            case "Suggestive": .suggestive
            case "NSFW": .nsfw
            default: .unknown
        }
        let viewer: AidokuRunner.Viewer = switch viewer {
            case "LeftToRight": .leftToRight
            case "RightToLeft": .rightToLeft
            case "Vertical": .vertical
            case "Webtoon": .webtoon
            default: .unknown
        }
        let updateStrategy: AidokuRunner.UpdateStrategy = switch updateStrategy {
            case "Never": .never
            default: .always
        }

        return .init(
            sourceKey: sourceKey,
            key: "\(id)",
            title: title,
            cover: URL(string: "api/v1/manga/\(id)/cover", relativeTo: baseUrl)?.absoluteString,
            artists: artists,
            authors: authors,
            description: description,
            url: URL(string: "manga/\(id)", relativeTo: baseUrl),
            tags: tags ?? [],
            status: status,
            contentRating: contentRating,
            viewer: viewer,
            updateStrategy: updateStrategy,
            nextUpdateTime: nextUpdateTime
        )
    }
}

struct SumidokuChapter: Decodable, Sendable {
    let id: Int
    let title: String?
    let chapterNumber: Float?
    let volumeNumber: Float?
    let dateUploaded: Int?
    let scanlators: [String]?
    let url: String?
    let language: String?
    let thumbnail: String?
    let locked: Bool?
    let isRead: Bool?
    let isBookmarked: Bool?
    let lastPageRead: Int?
    let pageCount: Int?
    let lastReadAt: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case chapterNumber = "chapter_number"
        case volumeNumber = "volume_number"
        case dateUploaded = "date_uploaded"
        case scanlators
        case url
        case language
        case thumbnail
        case locked
        case isRead
        case isBookmarked
        case lastPageRead
        case pageCount
        case lastReadAt
    }

    func intoChapter(baseUrl: URL) -> AidokuRunner.Chapter {
        .init(
            key: "\(id)",
            title: title?.isEmpty == false ? title : nil,
            chapterNumber: chapterNumber,
            volumeNumber: volumeNumber,
            dateUploaded: dateUploaded.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            scanlators: scanlators?.isEmpty == false ? scanlators : nil,
            url: URL(string: "reader/\(id)", relativeTo: baseUrl),
            language: language,
            thumbnail: thumbnail.flatMap { URL(sumidokuPath: $0, relativeTo: baseUrl)?.absoluteString },
            locked: locked ?? false
        )
    }
}

struct SumidokuPage: Decodable, Sendable {
    let content: SumidokuPageContent
    let thumbnail: String?
    let hasDescription: Bool
    let description: String?
    let index: Int

    func intoPage(baseUrl: URL, chapterId: Int) -> AidokuRunner.Page? {
        let content: AidokuRunner.PageContent
        switch self.content {
            case let .url(url, headers):
                guard let resolved = URL(sumidokuPath: url, relativeTo: baseUrl) else { return nil }
                content = .url(url: resolved, context: headers?.isEmpty == false ? headers : nil)
            case let .text(text):
                content = .text(text)
            case .serverBacked:
                guard let url = URL(string: "api/v1/chapter/\(chapterId)/page/\(index)", relativeTo: baseUrl) else {
                    return nil
                }
                content = .url(url: url)
        }

        return .init(
            content: content,
            thumbnail: thumbnail.flatMap { URL(sumidokuPath: $0, relativeTo: baseUrl) },
            hasDescription: hasDescription,
            description: description
        )
    }
}

enum SumidokuPageContent: Decodable, Sendable {
    case url(String, [String: String]?)
    case text(String)
    case serverBacked

    private enum CodingKeys: String, CodingKey {
        case Url
        case Text
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.Url) {
            let values = try container.decode([SumidokuUrlComponent].self, forKey: .Url)
            guard let url = values.first?.value else {
                throw DecodingError.dataCorrupted(.init(codingPath: [CodingKeys.Url], debugDescription: "Missing page URL"))
            }
            let headers = values.count > 1 ? values[1].headers : nil
            self = .url(url, headers)
        } else if container.contains(.Text) {
            self = .text(try container.decode(String.self, forKey: .Text))
        } else {
            // Image, Zip, Local, OpdsZip and Downloaded pages are served by the server page endpoint
            self = .serverBacked
        }
    }

    private struct SumidokuUrlComponent: Decodable {
        let value: String?
        let headers: [String: String]?

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) {
                self.value = string
                self.headers = nil
            } else {
                self.value = nil
                self.headers = try? container.decode([String: String].self)
            }
        }
    }
}

extension URL {
    /// Resolves a server-returned path against the configured server URL.
    /// Server-relative paths ("/api/...") are resolved under the base path so
    /// servers hosted under a sub-path (e.g. https://host/sumidoku/) keep working.
    init?(sumidokuPath path: String, relativeTo baseUrl: URL) {
        let isServerRelative = path.hasPrefix("/") && !path.hasPrefix("//")
        self.init(string: isServerRelative ? String(path.dropFirst()) : path, relativeTo: baseUrl)
    }
}

struct SumidokuProgressPatch: Encodable, Sendable {
    var lastPageRead: Int?
    var isRead: Bool?
}

struct SumidokuBatchProgressRequest: Encodable, Sendable {
    let chapterIds: [Int]
    let isRead: Bool
}

struct SumidokuChapterProgress: Decodable, Sendable {
    let lastPageRead: Int
    let isRead: Bool
    let isBookmarked: Bool
}

struct SumidokuUpdatedResponse: Decodable, Sendable {
    let updated: Int
}
