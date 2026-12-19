//
//  DiscoverFeed.swift
//  Aidoku
//
//  Builds the home page's rows from the listings the installed sources provide,
//  so the app opens on trending, latest and new titles instead of an empty page.
//

import AidokuRunner
import Combine
import Foundation

/// A manga shown in one of the home page rows.
struct FeedItem: Identifiable {
    let id: String
    let mangaId: MangaIdentifier
    let title: String
    let cover: String
    let sourceName: String?
    let source: AidokuRunner.Source?
    let subtitle: String?
    /// Position in a ranked row, drawn over the cover.
    let rank: Int?
}

/// A row of manga pulled from a source listing.
struct FeedRail: Identifiable {
    let id: String
    let title: String
    let items: [FeedItem]
    let listing: AidokuRunner.Listing?
    let source: AidokuRunner.Source?
}

@MainActor
final class DiscoverFeed: ObservableObject {
    @Published private(set) var spotlight: FeedItem?
    @Published private(set) var rails: [FeedRail] = []
    @Published private(set) var isLoading = true

    private var lastLoaded: Date?
    private var listingCache: [String: [AidokuRunner.Listing]] = [:]
    private var usedListings = Set<String>()
    private var cancellables = Set<AnyCancellable>()

    init() {
        NotificationCenter.default.publisher(for: .updateSourceList)
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.load()
                }
            }
            .store(in: &cancellables)
    }

    /// Loads the rows the first time the page appears, and refreshes stale ones.
    func loadIfNeeded() async {
        if let lastLoaded, Date().timeIntervalSince(lastLoaded) < 300 {
            return
        }
        await load()
    }

    func load() async {
        let sources = await installedSources()
        guard !sources.isEmpty else {
            spotlight = nil
            rails = []
            isLoading = false
            return
        }

        listingCache = [:]
        usedListings = []
        var newRails: [FeedRail] = []

        if let match = await firstMatch(
            across: ordered(sources, preferring: "mangadex"),
            keywords: ["trending", "popular", "top", "hot", "ranking"]
        ) {
            let items = items(from: match.entries, ranked: true, source: match.source)
            spotlight = items.first
            if !items.isEmpty {
                newRails.append(FeedRail(
                    id: "trending",
                    title: NSLocalizedString("Trending now", comment: ""),
                    items: items,
                    listing: match.listing,
                    source: match.source
                ))
            }
        }

        if let match = await firstMatch(
            across: ordered(sources, preferring: "mangafire"),
            keywords: ["latest", "recent", "update", "new"]
        ) {
            let items = items(from: match.entries, ranked: false, source: match.source)
            if !items.isEmpty {
                newRails.append(FeedRail(
                    id: "latest",
                    title: NSLocalizedString("Latest updates", comment: ""),
                    items: items,
                    listing: match.listing,
                    source: match.source
                ))
            }
        }

        if let match = await firstMatch(
            across: ordered(sources, preferring: "mangadex"),
            keywords: ["new", "added", "release"]
        ) {
            let items = items(from: match.entries, ranked: false, source: match.source)
            if !items.isEmpty {
                newRails.append(FeedRail(
                    id: "new",
                    title: NSLocalizedString("New titles", comment: ""),
                    items: items,
                    listing: match.listing,
                    source: match.source
                ))
            }
        }

        rails = newRails
        isLoading = false
        lastLoaded = Date()
    }

    // MARK: Sources

    private struct InstalledSource {
        let id: String
        let name: String
        let source: AidokuRunner.Source
    }

    private func installedSources() async -> [InstalledSource] {
        let infos = await SourceManager.shared.getSourceInfos(includeDisabled: false)
        var result: [InstalledSource] = []
        for info in infos {
            guard let source = await SourceManager.shared.source(for: info.sourceId) else { continue }
            result.append(InstalledSource(id: info.sourceId, name: info.name, source: source))
        }
        return result.sorted { preference(of: $0.id) < preference(of: $1.id) }
    }

    /// MangaDex and MangaFire first, like the two sites feeding one page.
    private func preference(of sourceId: String) -> Int {
        let key = sourceId.lowercased()
        if key.contains("mangadex") { return 0 }
        if key.contains("mangafire") { return 1 }
        return 2
    }

    private func ordered(_ sources: [InstalledSource], preferring fragment: String) -> [InstalledSource] {
        let preferred = sources.filter { $0.id.lowercased().contains(fragment) }
        let rest = sources.filter { !$0.id.lowercased().contains(fragment) }
        return Array((preferred + rest).prefix(3))
    }

    // MARK: Listings

    private struct ListingMatch {
        let source: AidokuRunner.Source
        let listing: AidokuRunner.Listing
        let entries: [AidokuRunner.Manga]
    }

    private func firstMatch(
        across sources: [InstalledSource],
        keywords: [String]
    ) async -> ListingMatch? {
        for installed in sources {
            let listings: [AidokuRunner.Listing]
            if let cached = listingCache[installed.id] {
                listings = cached
            } else {
                listings = (try? await installed.source.getListings()) ?? []
                listingCache[installed.id] = listings
            }
            guard let listing = pickListing(in: listings, sourceId: installed.id, keywords: keywords) else {
                continue
            }
            guard let result = try? await installed.source.getMangaList(listing: listing, page: 1) else {
                continue
            }
            guard !result.entries.isEmpty else { continue }
            usedListings.insert("\(installed.id)|\(listing.id)")
            return ListingMatch(source: installed.source, listing: listing, entries: result.entries)
        }
        return nil
    }

    private func pickListing(
        in listings: [AidokuRunner.Listing],
        sourceId: String,
        keywords: [String]
    ) -> AidokuRunner.Listing? {
        let available = listings.filter { !usedListings.contains("\(sourceId)|\($0.id)") }
        guard !available.isEmpty else { return nil }
        let named = available.first { listing in
            let name = listing.name.lowercased()
            return keywords.contains { name.contains($0) }
        }
        return named ?? available.first
    }

    private func items(
        from entries: [AidokuRunner.Manga],
        ranked: Bool,
        source: AidokuRunner.Source
    ) -> [FeedItem] {
        entries.prefix(20).enumerated().map { index, manga in
            FeedItem(
                id: "\(manga.sourceKey).\(manga.key)",
                mangaId: manga.identifier,
                title: manga.title,
                cover: manga.cover ?? "",
                sourceName: SourceCatalog.name(for: manga.sourceKey),
                source: source,
                subtitle: subtitle(for: manga),
                rank: ranked ? index + 1 : nil
            )
        }
    }

    /// The author of a listing entry, or how the series is publishing.
    private func subtitle(for manga: AidokuRunner.Manga) -> String? {
        if let author = manga.authors?.first, !author.isEmpty {
            return author
        }
        return manga.status.title
    }
}
