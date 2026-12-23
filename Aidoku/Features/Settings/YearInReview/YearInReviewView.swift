//
//  YearInReviewView.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

struct YearInReviewView: View {
    let summary: YearInReviewSummary
    let timeZone: TimeZone

    @StateObject private var path = NavigationCoordinator(rootViewController: nil)
    @State private var revealedPages: Set<YearInReviewPage> = []
    @State private var settlingPage: YearInReviewPage?
    @State private var currentPage: YearInReviewPage = .intro
    @State private var headerPage: YearInReviewPage = .intro
    @State private var headerMovesWithPage = true
    @State private var navigationBarFrame: CGRect = .zero

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var headerUsesLightText: Bool {
        headerPage.hasBackground
    }

    var body: some View {
        PlatformNavigationStack {
            pager
                .ignoresSafeArea(.container)
                .navigationBarTitleDisplayMode(.inline)
                .modifier(ClearNavigationBar(lightStatusBar: headerUsesLightText))
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        YearInReviewHeaderAnchor(path: path)
                            .frame(width: 1, height: 1)
                            .allowsHitTesting(false)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        CloseButton(action: dismiss.callAsFunction)
                    }
                }
        }
        .onAppear {
            revealedPages.insert(.intro)
        }
    }

    private var pager: some View {
        GeometryReader { container in
            YearInReviewVerticalPager(
                path: path,
                selection: Binding(
                    get: { currentPage.rawValue },
                    set: { if let page = YearInReviewPage(rawValue: $0) { currentPage = page } }
                ),
                headerCenterOffset: navigationBarFrame.midY,
                onNavigationBarFrameChanged: { frame in
                    if navigationBarFrame != frame {
                        navigationBarFrame = frame
                    }
                },
                onTransitionStart: { source, destination in
                    headerMovesWithPage = min(source, destination) == 0
                },
                onHeaderPageChanged: { index in
                    guard let page = YearInReviewPage(rawValue: index) else { return }
                    headerPage = page
                },
                onSettling: { index in
                    settlingPage = YearInReviewPage(rawValue: index)
                },
                onSettled: { index in
                    guard let page = YearInReviewPage(rawValue: index) else { return }
                    revealedPages.insert(page)
                    settlingPage = nil
                    headerMovesWithPage = page == .intro
                    headerPage = page
                },
                pages: YearInReviewPage.allCases.map { page in
                    YearInReviewPageView(
                        page: page,
                        summary: summary,
                        isActive: currentPage == page,
                        isRevealed: revealedPages.contains(page) || settlingPage == page,
                        showsHeader: page == .minutes && headerMovesWithPage,
                        headerUsesLightText: headerUsesLightText,
                        navigationBarFrame: navigationBarFrame
                    )
                    .environmentObject(path)
                    .environment(\.timeZone, timeZone)
                    .foregroundStyle(.primary)
                    .environment(\.colorScheme, page.hasBackground ? .dark : colorScheme)
                }
            )
            .frame(width: container.size.width, height: container.size.height)
            .overlay(alignment: .topLeading) {
                if !headerMovesWithPage && currentPage != .intro && !navigationBarFrame.isEmpty {
                    YearInReviewHeader(usesLightText: headerUsesLightText)
                        .frame(width: navigationBarFrame.width, height: navigationBarFrame.height, alignment: .leading)
                        .position(x: navigationBarFrame.midX, y: navigationBarFrame.midY)
                }
            }
        }
        .background(Color(uiColor: .systemBackground))
    }
}

private struct ClearNavigationBar: ViewModifier {
    let lightStatusBar: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbarColorScheme(lightStatusBar ? .dark : nil, for: .navigationBar)
#if !os(visionOS)
                .scrollEdgeEffectHidden(true, for: .top)
#endif
        } else if #available(iOS 16, *) {
            content
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbarColorScheme(lightStatusBar ? .dark : nil, for: .navigationBar)
        } else {
            content
        }
    }
}
