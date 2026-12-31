//
//  MacMangaListView.swift
//  Aidoku (macOS)
//
//  SwiftUI replacement for the UIKit MangaListViewController: a paged,
//  adaptive grid of source results (author/tag searches, listings).
//

#if os(macOS)
import AidokuRunner
import SwiftUI

struct MacMangaListView: View {
    let source: AidokuRunner.Source
    let title: String
    let getEntries: (Int) async throws -> AidokuRunner.MangaPageResult

    @EnvironmentObject private var path: NavigationCoordinator

    @State private var entries: [AidokuRunner.Manga] = []
    @State private var page = 0
    @State private var hasNextPage = true
    @State private var isLoading = false
    @State private var error: Error?

    init(
        source: AidokuRunner.Source,
        title: String,
        getEntries: @escaping (Int) async throws -> AidokuRunner.MangaPageResult
    ) {
        self.source = source
        self.title = title
        self.getEntries = getEntries
    }

    var body: some View {
        Group {
            if let error, entries.isEmpty {
                ErrorView(error: error, restart: { try await source.restart() }) {
                    await reload()
                }
            } else if entries.isEmpty && !hasNextPage {
                ContentUnavailableView(NSLocalizedString("NO_RESULTS"), systemImage: "magnifyingglass")
            } else {
                MacMangaGrid(source: source, entries: entries) { manga in
                    path.push(MangaView(source: source, manga: manga, path: path))
                } onReachEnd: {
                    Task { await loadNextPage() }
                } footer: {
                    if hasNextPage {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding()
                            .onAppear { Task { await loadNextPage() } }
                    }
                }
            }
        }
        .navigationTitle(title)
        .task {
            if entries.isEmpty {
                await loadNextPage()
            }
        }
    }

    private func reload() async {
        entries = []
        page = 0
        hasNextPage = true
        error = nil
        await loadNextPage()
    }

    private func loadNextPage() async {
        guard hasNextPage, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await getEntries(page + 1)
            page += 1
            let existing = Set(entries.map(\.key))
            entries.append(contentsOf: result.entries.filter { !existing.contains($0.key) })
            hasNextPage = result.hasNextPage && !result.entries.isEmpty
        } catch {
            self.error = error
            hasNextPage = false
        }
    }
}

/// Adaptive cover grid: column count follows the window width, so it works in
/// narrow (portrait-like) and wide (landscape-like) windows alike.
struct MacMangaGrid<Footer: View>: View {
    var source: AidokuRunner.Source?
    let entries: [AidokuRunner.Manga]
    var minItemWidth: CGFloat = 130
    var onSelect: (AidokuRunner.Manga) -> Void
    var onReachEnd: (() -> Void)?
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: minItemWidth, maximum: minItemWidth * 1.6), spacing: 12)],
                spacing: 12
            ) {
                ForEach(entries, id: \.key) { manga in
                    Button {
                        onSelect(manga)
                    } label: {
                        MangaGridItem(
                            source: source ?? SourceManager.shared.store.source(for: manga.sourceKey),
                            title: manga.title,
                            coverImage: manga.cover ?? ""
                        )
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if manga.key == entries.last?.key {
                            onReachEnd?()
                        }
                    }
                }
            }
            .padding(16)
            footer()
        }
    }
}
#endif
