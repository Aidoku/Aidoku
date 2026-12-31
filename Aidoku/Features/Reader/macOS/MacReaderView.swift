//
//  MacReaderView.swift
//  Aidoku (macOS)
//
//  Native macOS reader. The iOS reader (ReaderViewController + Texture) is UIKit-only.
//

#if os(macOS)
import AidokuRunner
import SwiftUI

/// Same name and initializer as the iOS SwiftUI reader wrapper so shared call sites compile unchanged.
struct SwiftUIReaderNavigationController: View {
    let source: AidokuRunner.Source?
    let manga: AidokuRunner.Manga
    let chapter: AidokuRunner.Chapter
    var startPage: Int?

    init(
        source: AidokuRunner.Source?,
        manga: AidokuRunner.Manga,
        chapter: AidokuRunner.Chapter,
        startPage: Int? = nil
    ) {
        self.source = source
        self.manga = manga
        self.chapter = chapter
        self.startPage = startPage
    }

    var body: some View {
        MacReaderView(source: source, manga: manga, chapter: chapter, startPage: startPage)
    }
}

struct MacReaderView: View {
    let source: AidokuRunner.Source?
    let manga: AidokuRunner.Manga
    let chapter: AidokuRunner.Chapter
    var startPage: Int?

    var body: some View {
        // TODO(macOS-port): replaced by the real reader in the Reader stage.
        VStack {
            Text(chapter.formattedTitle())
            Button(NSLocalizedString("CLOSE")) { UIApplication.shared.appDelegate?.closeReader() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}
#endif
