//
//  MangaCommentsView.swift
//  Aidoku
//

import AidokuRunner
import SafariServices
import SwiftUI

struct MangaCommentsView: View {
    let source: AidokuRunner.Source
    let mangaKey: String
    let parent: MangaComment?
    @StateObject private var viewModel: ViewModel
    @EnvironmentObject private var path: NavigationCoordinator

    init(source: AidokuRunner.Source, mangaKey: String, parent: MangaComment? = nil) {
        self.source = source
        self.mangaKey = mangaKey
        self.parent = parent
        _viewModel = StateObject(wrappedValue: ViewModel { page in
            try await source.getMangaComments(.init(mangaKey: mangaKey, page: page, parentId: parent?.id))
        })
    }

    var body: some View {
        List {
            if let website = viewModel.website {
                Button {
                    path.present(SFSafariViewController(url: website))
                } label: {
                    Label(NSLocalizedString("DISCUSS_ON_WEBSITE"), systemImage: "safari")
                }
            }

            if let parent {
                CommentBody(comment: parent)
                    .padding(.vertical, 6)
                    .listRowBackground(Color(uiColor: .secondarySystemBackground))
            }

            ForEach(viewModel.comments) { comment in
                VStack(alignment: .leading, spacing: 10) {
                    CommentBody(comment: comment)
                    if parent == nil, let count = comment.replyCount, count > 0 {
                        Button {
                            let view = MangaCommentsView(source: source, mangaKey: mangaKey, parent: comment)
                            path.push(view, title: NSLocalizedString("COMMENT_REPLIES"))
                        } label: {
                            Label("\(NSLocalizedString("COMMENT_REPLIES")) (\(count))", systemImage: "arrowshape.turn.up.left")
                                .font(.subheadline)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.vertical, 6)
            }

            Group {
                if viewModel.isLoading {
                    ProgressView()
                } else if let page = viewModel.failedPage {
                    VStack(spacing: 10) {
                        Text(NSLocalizedString("COMMENTS_LOAD_FAILED"))
                            .foregroundStyle(.secondary)
                        Button(NSLocalizedString("RETRY")) {
                            Task { await viewModel.load(page: page) }
                        }
                    }
                } else if let page = viewModel.nextPage, page > 1 {
                    Button(NSLocalizedString("VIEW_MORE")) {
                        Task { await viewModel.load(page: page) }
                    }
                } else if viewModel.comments.isEmpty && viewModel.nextPage == nil {
                    Text(NSLocalizedString("NO_COMMENTS"))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .task {
            if viewModel.nextPage == 1 && viewModel.failedPage == nil {
                await viewModel.load(page: 1)
            }
        }
        .refreshable {
            await viewModel.load(page: 1)
        }
    }
}

private struct CommentBody: View {
    let comment: MangaComment
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(comment.author.isEmpty ? NSLocalizedString("UNKNOWN") : comment.author)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 6)
                if let date = comment.date {
                    Text(date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if comment.concealed == true && !revealed {
                Button {
                    revealed = true
                } label: {
                    Label(NSLocalizedString("SHOW_HIDDEN_COMMENT"), systemImage: "eye.slash")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
            } else {
                Text(verbatim: comment.text)
                    .textSelection(.enabled)
            }
        }
    }
}
