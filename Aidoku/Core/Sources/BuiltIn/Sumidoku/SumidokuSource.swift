//
//  SumidokuSource.swift
//  Aidoku
//

import AidokuRunner
import Foundation
import UIKit

extension AidokuRunner.Source {
    static func sumidoku(
        key: String = "sumidoku",
        name: String,
        server: String
    ) -> AidokuRunner.Source {
        .init(
            url: nil,
            key: key,
            name: name,
            version: 1,
            languages: ["multi"],
            urls: UserDefaults.standard.string(forKey: "\(key).server")
                .flatMap { URL(string: $0) }
                .flatMap { [$0] } ?? [],
            contentRating: .safe,
            config: .init(
                languageSelectType: .single,
                supportsAuthorSearch: true,
                supportsTagSearch: true
            ),
            staticListings: [],
            staticFilters: [
                .init(
                    id: "author",
                    title: NSLocalizedString("AUTHOR"),
                    value: .text(placeholder: NSLocalizedString("AUTHOR_NAME"))
                )
            ],
            staticSettings: [],
            runner: SumidokuSourceRunner(sourceKey: key, name: name, server: server)
        )
    }
}

actor SumidokuSourceRunner: Runner {
    static let sourceKeyPrefix = "sumidoku"

    let sourceKey: String
    let helper: SumidokuHelper

    let features: SourceFeatures = .init(
        providesListings: true,
        dynamicFilters: true,
        dynamicSettings: true,
        providesImageRequests: true,
        providesBaseUrl: true,
        handlesNotifications: true,
        handlesDeepLinks: true,
        handlesBasicLogin: true
    )

    private var name: String
    private var server: String
    private var sessionRefresh: Task<Void, Never>?

    init(sourceKey: String, name: String, server: String) {
        self.sourceKey = sourceKey
        self.helper = .init(sourceKey: sourceKey)
        self.name = name
        self.server = server
    }

    private enum SortOption: String, CaseIterable {
        case added
        case title
        case lastRead
        case latestChapter
        case unread

        var title: String {
            switch self {
                case .added: NSLocalizedString("SORT_DATE_ADDED")
                case .title: NSLocalizedString("SORT_TITLE")
                case .lastRead: NSLocalizedString("SORT_LAST_READ")
                case .latestChapter: NSLocalizedString("SORT_LAST_UPDATED")
                case .unread: NSLocalizedString("SORT_UNREAD_CHAPTERS")
            }
        }
    }

    func getSearchMangaList(query: String?, page: Int, filters: [AidokuRunner.FilterValue]) async throws -> AidokuRunner.MangaPageResult {
        let baseUrl = try helper.getConfiguredServer()
        guard
            let libraryUrl = URL(string: "api/v1/library", relativeTo: baseUrl),
            var components = URLComponents(url: libraryUrl, resolvingAgainstBaseURL: true)
        else {
            throw SourceError.message("INVALID_SERVER_URL")
        }

        var sort = SortOption.added
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "page", value: "\(max(page, 1))")
        ]
        if let query, !query.isEmpty {
            queryItems.append(URLQueryItem(name: "search", value: query))
        }

        for filter in filters {
            switch filter {
                case let .sort(value):
                    sort = SortOption.allCases[safe: Int(value.index)] ?? sort
                case let .select(id, value) where !value.isEmpty:
                    switch id {
                        case "category": queryItems.append(URLQueryItem(name: "categoryId", value: value))
                        case "genre": queryItems.append(URLQueryItem(name: "tag", value: value))
                        default: break
                    }
                case let .multiselect(id, included, excluded):
                    let (includeKey, excludeKey): (String?, String?) = switch id {
                        case "source": ("source", "sourceExclude")
                        case "status": ("filter", "filterExclude")
                        case "contentRating": ("contentRating", "contentRatingExclude")
                        case "genre": ("tag", "tagExclude")
                        default: (nil, nil)
                    }
                    if let includeKey, !included.isEmpty {
                        queryItems.append(URLQueryItem(name: includeKey, value: included.joined(separator: ",")))
                    }
                    if let excludeKey, !excluded.isEmpty {
                        queryItems.append(URLQueryItem(name: excludeKey, value: excluded.joined(separator: ",")))
                    }
                case let .text(id, value) where !value.isEmpty:
                    if id == "author" {
                        queryItems.append(URLQueryItem(name: "author", value: value))
                    }
                default:
                    continue
            }
        }
        queryItems.append(URLQueryItem(name: "sort", value: sort.rawValue))
        components.queryItems = queryItems

        guard let url = components.url else {
            throw SourceError.message("INVALID_SERVER_URL")
        }
        let response: SumidokuLibraryPage = try await helper.request(url: url)
        return .init(
            entries: response.entries.map { $0.intoManga(sourceKey: sourceKey, baseUrl: baseUrl) },
            hasNextPage: response.hasNextPage
        )
    }

    func getMangaUpdate(manga: AidokuRunner.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> AidokuRunner.Manga {
        guard let mangaId = Int(manga.key) else { throw SourceError.message("INVALID_KEY") }
        let baseUrl = try helper.getConfiguredServer()
        var manga = manga

        if needsDetails {
            let details: SumidokuManga = try await helper.request(path: "api/v1/manga/\(mangaId)")
            manga = manga.copy(from: details.intoManga(sourceKey: sourceKey, baseUrl: baseUrl))
        }
        if needsChapters {
            let chapters: [SumidokuChapter] = try await helper.request(
                path: "api/v1/manga/\(mangaId)/chapters?sort=chapter&order=desc"
            )
            manga.chapters = chapters.map { $0.intoChapter(baseUrl: baseUrl) }
        }
        return manga
    }

    func getPageList(manga _: AidokuRunner.Manga, chapter: AidokuRunner.Chapter) async throws -> [AidokuRunner.Page] {
        guard let chapterId = Int(chapter.key) else { throw SourceError.message("INVALID_KEY") }
        let baseUrl = try helper.getConfiguredServer()
        let pages: [SumidokuPage] = try await helper.request(path: "api/v1/chapter/\(chapterId)/pages")
        return pages.compactMap { $0.intoPage(baseUrl: baseUrl, chapterId: chapterId) }
    }

    func getImageRequest(url: String, context: PageContext?) async throws -> URLRequest {
        guard let url = URL(string: url) else { throw SourceError.message("INVALID_URL") }
        var request = URLRequest(url: url)
        // headers provided by the server for the page (e.g. Referer)
        for (field, value) in context ?? [:] {
            request.setValue(value, forHTTPHeaderField: field)
        }
        if request.value(forHTTPHeaderField: "Accept") == nil {
            request.setValue("image/*", forHTTPHeaderField: "Accept")
        }
        if let serverUrl = try? helper.getConfiguredServer(), url.absoluteString.hasPrefix(serverUrl.absoluteString) {
            await refreshSessionIfNeeded()
            helper.authorize(request: &request)
        }
        return request
    }

    /// Renews an expiring basic-login token once, even when many images are requested at the same time.
    private func refreshSessionIfNeeded() async {
        if let sessionRefresh {
            await sessionRefresh.value
            return
        }
        let task = Task { [helper] in await helper.refreshSessionIfNeeded() }
        sessionRefresh = task
        await task.value
        sessionRefresh = nil
    }

    func getBaseUrl() async throws -> URL? {
        try helper.getConfiguredServer()
    }

    func handleDeepLink(url: String) async throws -> DeepLinkResult? {
        let baseUrl = try helper.getConfiguredServer()
        guard
            let url = URL(string: url),
            url.scheme?.lowercased() == baseUrl.scheme?.lowercased(),
            url.host?.lowercased() == baseUrl.host?.lowercased(),
            url.port == baseUrl.port
        else { return nil }
        // the link must live under the configured base path (servers can be hosted under a sub-path)
        let basePath = baseUrl.pathComponents.filter { $0 != "/" }
        let path = url.pathComponents.filter { $0 != "/" }
        guard path.starts(with: basePath) else { return nil }
        let components = Array(path.dropFirst(basePath.count))
        if components.count == 2, components[0] == "manga", Int(components[1]) != nil {
            return .init(mangaKey: components[1])
        }
        return nil
    }

    func handleBasicLogin(key _: String, username: String, password: String) async throws -> Bool {
        let server = try helper.getConfiguredServer()
        guard let response = await SumidokuHelper.login(server: server, username: username, password: password) else {
            return false
        }

        helper.storeSession(response)
        UserDefaults.standard.setValue(nil, forKey: "\(sourceKey).login_key")
        return true
    }

    func handleNotification(notification: String) async throws {
        switch notification {
            case "login":
                let isLoggedIn = UserDefaults.standard.value(forKey: "\(sourceKey).login") != nil
                if !isLoggedIn {
                    helper.clearSession()
                    // make sure stored credentials can't silently log back in on the next 401
                    UserDefaults.standard.removeObject(forKey: "\(sourceKey).login.username")
                    UserDefaults.standard.removeObject(forKey: "\(sourceKey).login.password")
                }

            case "login_key":
                let apiKey = UserDefaults.standard.string(forKey: "\(sourceKey).login_key") ?? ""
                if apiKey.isEmpty {
                    if UserDefaults.standard.value(forKey: "\(sourceKey).login") == nil {
                        helper.clearSession()
                    }
                } else {
                    let server = try helper.getConfiguredServer()
                    guard await SumidokuHelper.checkApiKey(server: server, apiKey: apiKey) else {
                        LogManager.logger.error("Sumidoku: Failed to log in with provided API key")
                        // don't keep an invalid key around, otherwise settings would treat it as
                        // logged in and hide the basic login option
                        UserDefaults.standard.removeObject(forKey: "\(sourceKey).login_key")
                        return
                    }
                    helper.clearSession()
                    UserDefaults.standard.setValue(apiKey, forKey: "\(sourceKey).token")
                    // clear basic login so it doesn't override the API key
                    UserDefaults.standard.setValue(nil, forKey: "\(sourceKey).login")
                    UserDefaults.standard.setValue(nil, forKey: "\(sourceKey).login.username")
                    UserDefaults.standard.setValue(nil, forKey: "\(sourceKey).login.password")
                }

            case "name_change":
                let key = "\(sourceKey).name"
                let newValue = UserDefaults.standard.string(forKey: key) ?? ""

                // ensure normalized value
                let normalizedValue = newValue.trimmingCharacters(in: .whitespaces)
                if newValue != normalizedValue {
                    UserDefaults.standard.set(normalizedValue, forKey: key)
                    return // the function will be called again with the new value
                }

                if newValue != name {
                    // update db source config with new name
                    name = newValue
                    Task {
                        await updateSourceConfig(updateSourceList: true)
                    }
                }

            case "server_change":
                let key = "\(sourceKey).server"
                let newValue = UserDefaults.standard.string(forKey: key) ?? ""

                // ensure normalized value
                let normalizedValue = (newValue.last == "/" ? String(newValue[..<newValue.index(before: newValue.endIndex)]) : newValue)
                    .trimmingCharacters(in: .whitespaces)
                if newValue != normalizedValue {
                    UserDefaults.standard.set(normalizedValue, forKey: key)
                    return // the function will be called again with the new value
                }

                if newValue != server {
                    // update db source config with new server url
                    server = newValue
                    Task {
                        await updateSourceConfig()
                    }
                }

            default:
                break
        }
    }

    private func updateSourceConfig(updateSourceList: Bool = false) async {
        let config = CustomSourceConfig.sumidoku(.init(key: sourceKey, name: name, server: server))
        await SourceManager.shared.updateCustomSource(key: sourceKey, config: config, updateSourceList: updateSourceList)
    }
}

// MARK: Settings
extension SumidokuSourceRunner {
    func getSettings() async throws -> [Setting] {
        var settings: [Setting] = [
            .init(
                title: "SOURCE_NAME",
                value: .group(.init(
                    footer: "SOURCE_NAME_INFO",
                    items: [
                        .init(
                            key: "name",
                            notification: "name_change",
                            value: .text(.init(
                                placeholder: NSLocalizedString("SUMIDOKU"),
                                returnKeyType: UIReturnKeyType.done.rawValue,
                                autocorrectionDisabled: true,
                                defaultValue: name
                            ))
                        )
                    ]
                ))
            ),
            .init(
                title: "SERVER_URL",
                value: .group(.init(
                    footer: "SERVER_URL_INFO",
                    items: [
                        .init(
                            key: "server",
                            notification: "server_change",
                            refreshes: ["settings", "content", "filters"],
                            value: .text(.init(
                                placeholder: "http://127.0.0.1:3000",
                                autocapitalizationType: UITextAutocapitalizationType.none.rawValue,
                                keyboardType: UIKeyboardType.URL.rawValue,
                                returnKeyType: UIReturnKeyType.done.rawValue,
                                autocorrectionDisabled: true,
                                defaultValue: server
                            ))
                        )
                    ]
                ))
            )
        ]

        let isApiKeyLoggedIn = UserDefaults.standard.string(forKey: "\(sourceKey).login_key")?.isEmpty == false
        settings.append(
            .init(
                value: .group(.init(
                    footer: "API_KEY_LOGIN_INFO",
                    items: [
                        .init(
                            key: "login_key",
                            title: "API_KEY",
                            notification: "login_key",
                            requires: "server",
                            refreshes: ["content", "filters", "settings"],
                            value: .text(.init(
                                placeholder: NSLocalizedString("API_KEY"),
                                autocapitalizationType: UITextAutocapitalizationType.none.rawValue,
                                returnKeyType: UIReturnKeyType.done.rawValue,
                                autocorrectionDisabled: true
                            ))
                        )
                    ]
                ))
            )
        )

        // keep the name/server fields editable even when no valid server is configured
        guard let serverUrl = try? helper.getConfiguredServer() else {
            return settings
        }
        let isBasicLoggedIn = UserDefaults.standard.value(forKey: "\(sourceKey).login") != nil
        let authEnabled = await SumidokuHelper.getAuthStatus(server: serverUrl)?.enabled ?? isBasicLoggedIn
        if authEnabled, !isApiKeyLoggedIn {
            settings.append(
                .init(
                    value: .group(.init(
                        items: [
                            .init(
                                key: "login",
                                title: "BASIC_LOGIN",
                                notification: "login",
                                requires: "server",
                                refreshes: ["content", "filters", "settings"],
                                value: .login(.init(method: .basic))
                            )
                        ]
                    ))
                )
            )
        }

        return settings
    }
}

// MARK: Search Filters
extension SumidokuSourceRunner {
    func getSearchFilters() async throws -> [AidokuRunner.Filter] {
        async let categoriesRequest: [SumidokuCategory] = helper.request(path: "api/v1/categories")
        async let sourcesRequest: [SumidokuSource] = helper.request(path: "api/v1/sources")
        async let countsRequest: [SumidokuSourceCount] = helper.request(path: "api/v1/library/source-counts")

        let (categories, sources, counts) = try await (categoriesRequest, sourcesRequest, countsRequest)

        var filters: [AidokuRunner.Filter] = [
            .init(
                id: "sort",
                title: NSLocalizedString("SORT"),
                value: .sort(
                    canAscend: false,
                    options: SortOption.allCases.map(\.title),
                    defaultValue: .init(index: 0, ascending: false)
                )
            )
        ]

        let activeCategories = categories.filter { $0.mangaCount > 0 }
        if !activeCategories.isEmpty {
            filters.append(
                .init(
                    id: "category",
                    title: NSLocalizedString("CATEGORY"),
                    value: .select(.init(
                        options: [NSLocalizedString("ALL"), NSLocalizedString("NONE")] + activeCategories.map(\.name),
                        ids: ["", "0"] + activeCategories.map { "\($0.id)" }
                    ))
                )
            )
        }

        let inLibrarySourceIds = Set(counts.filter { $0.mangaCount > 0 }.map(\.sourceId))
        let librarySources = sources.filter { $0.enabled && inLibrarySourceIds.contains($0.id) }
        if !librarySources.isEmpty {
            filters.append(
                .init(
                    id: "source",
                    title: NSLocalizedString("SOURCES"),
                    value: .multiselect(.init(
                        canExclude: true,
                        options: librarySources.map(\.name),
                        ids: librarySources.map { "\($0.id)" }
                    ))
                )
            )
        }

        filters.append(contentsOf: [
            .init(
                id: "status",
                title: NSLocalizedString("STATUS"),
                value: .multiselect(.init(
                    canExclude: true,
                    options: [
                        NSLocalizedString("UNREAD"),
                        NSLocalizedString("DOWNLOADED"),
                        NSLocalizedString("STATUS_COMPLETED"),
                        NSLocalizedString("IS_TRACKING")
                    ],
                    ids: ["unread", "downloaded", "completed", "tracked"]
                ))
            ),
            .init(
                id: "contentRating",
                title: NSLocalizedString("CONTENT_RATING"),
                value: .multiselect(.init(
                    canExclude: true,
                    options: [
                        AidokuRunner.ContentRating.safe.title,
                        AidokuRunner.ContentRating.suggestive.title,
                        AidokuRunner.ContentRating.nsfw.title
                    ],
                    ids: ["1", "2", "3"]
                ))
            )
        ])

        return filters
    }
}
