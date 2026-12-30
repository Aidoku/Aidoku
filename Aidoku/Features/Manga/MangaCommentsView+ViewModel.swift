//
//  MangaCommentsView+ViewModel.swift
//  Aidoku
//

import Foundation
import Combine

extension MangaCommentsView {
    @MainActor
    final class ViewModel: ObservableObject {
        @Published private(set) var comments: [MangaComment] = []
        @Published private(set) var website: URL?
        @Published private(set) var isLoading = false
        @Published private(set) var nextPage: Int? = 1
        @Published private(set) var failedPage: Int?

        private let fetch: (Int) async throws -> MangaCommentPage

        init(fetch: @escaping (Int) async throws -> MangaCommentPage) {
            self.fetch = fetch
        }

        func load(page: Int) async {
            guard !isLoading else { return }
            isLoading = true
            defer { isLoading = false }
            failedPage = nil
            do {
                let result = try await fetch(page)
                try Task.checkCancellation()
                var ids = page == 1 ? Set<String>() : Set(comments.map(\.id))
                let added = result.comments.filter { ids.insert($0.id).inserted }
                if page == 1 {
                    website = result.websiteURL
                    comments = added
                } else {
                    comments.append(contentsOf: added)
                }
                nextPage = result.hasMore && !added.isEmpty ? page + 1 : nil
            } catch {
                if !Task.isCancelled {
                    failedPage = page
                }
            }
        }
    }
}
