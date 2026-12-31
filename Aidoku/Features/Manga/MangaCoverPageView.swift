//
//  CoverView.swift
//  Aidoku
//
//  Created by Skitty on 9/25/23.
//

import AidokuRunner
import Nuke
import NukeUI
import SwiftUI
import UniformTypeIdentifiers

struct MangaCoverPageView: View {
    let source: AidokuRunner.Source?
    @State var manga: AidokuRunner.Manga
    @State var inLibrary: Bool?

    @State private var hasEditedCover = false
    @State private var alternateCovers: [String] = []
    @State private var error: Error?

    @State private var showImagePicker = false
    @State private var uploadedCover: UIImage?

    @Environment(\.dismiss) private var dismiss

    init(source: AidokuRunner.Source?, manga: AidokuRunner.Manga, inLibrary: Bool? = nil) {
        self.source = source
        self._manga = State(initialValue: manga)
        self._inLibrary = State(initialValue: inLibrary)

#if !os(macOS)
        UIPageControl.appearance().currentPageIndicatorTintColor = UIColor(.primary)
        UIPageControl.appearance().pageIndicatorTintColor = UIColor(.secondary)
#endif
    }

    var body: some View {
        PlatformNavigationStack {
            VStack {
#if os(macOS)
                // macOS: horizontally paged scroll view (page-style TabView is iOS-only)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        coverPages
                            .containerRelativeFrame(.horizontal)
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
#else
                TabView {
                    coverPages
                }
                .tabViewStyle(.page)
#endif

                if inLibrary == true || manga.isLocal() {
                    HStack {
                        Button {
                            showImagePicker = true
                        } label: {
                            Text(NSLocalizedString("UPLOAD_CUSTOM_COVER"))
                        }
                        .buttonStyle(.bordered)

                        if source != nil && hasEditedCover && !manga.isLocal() {
                            Button {
                                Task {
                                    let newUrl = await MangaManager.shared.resetCover(manga: manga)
                                    if let newUrl {
                                        setCover(url: newUrl, original: true)
                                    }
                                }
                            } label: {
                                Text(NSLocalizedString("RESET_COVER"))
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .background(Color(uiColor: .systemBackground)) // ios 26 has no background color
            .navigationTitle(NSLocalizedString("COVER"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton {
                        dismiss()
                    }
                }
            }
#if os(macOS)
            .fileImporter(isPresented: $showImagePicker, allowedContentTypes: [.image]) { result in
                guard case let .success(url) = result else { return }
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                uploadedCover = NSImage(contentsOf: url)
            }
#else
            .sheet(isPresented: $showImagePicker) {
                ImagePicker(image: $uploadedCover)
                    .ignoresSafeArea()
            }
#endif
            .onChange(of: uploadedCover) { newImage in
                guard let newImage else { return }

                Task {
                    let newUrl = await MangaManager.shared.setCover(
                        manga: manga,
                        cover: newImage
                    )
                    if let newUrl {
                        setCover(url: newUrl)
                    }
                }
            }
            .task {
                (hasEditedCover, inLibrary) = await CoreDataManager.shared.container.performBackgroundTask { [manga, inLibrary] context in
                    let hasEditedCover = CoreDataManager.shared.hasEditedKey(
                        mangaId: manga.identifier,
                        key: .cover,
                        context: context
                    )
                    var inLibrary = inLibrary
                    if inLibrary == nil {
                        inLibrary = CoreDataManager.shared.hasLibraryManga(
                            mangaId: manga.identifier,
                            context: context
                        )
                    }
                    return (hasEditedCover, inLibrary)
                }
                await loadCovers()
            }
        }
    }

    @ViewBuilder
    private var coverPages: some View {
        view(coverImage: manga.cover ?? "")
        if let error {
            ErrorView(
                error: error,
                restart: { try await source?.restart() },
                retry: loadCovers
            )
        } else {
            ForEach(alternateCovers, id: \.self) { cover in
                if cover != manga.cover {
                    view(coverImage: cover)
                }
            }
        }
    }

    func view(coverImage: String) -> some View {
        VStack(alignment: .center) {
            Spacer()
            MangaCoverView(source: source, coverImage: coverImage, contentMode: .fit)
#if !os(macOS)
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 5, style: .continuous))
#endif
                .contextMenu {
                    if let url = URL(string: coverImage) {
                        Button {
#if os(macOS)
                            Task {
                                do {
                                    let image = try await loadImage(url: url)
                                    PlatformShare.save(image: image, suggestedName: manga.title)
                                } catch {
                                    LogManager.logger.error("Error loading image: \(error)")
                                }
                            }
#else
                            if let viewController = UIApplication.shared.firstKeyWindow?.rootViewController {
                                Task {
                                    do {
                                        let image = try await loadImage(url: url)
                                        image.saveToAlbum(viewController: viewController)
                                    } catch {
                                        LogManager.logger.error("Error loading image: \(error)")
                                    }
                                }
                            }
#endif
                        } label: {
                            Label(NSLocalizedString("SAVE_TO_PHOTOS"), systemImage: "photo")
                        }
                        if coverImage != manga.cover {
                            Button {
                                Task {
                                    await CoreDataManager.shared.setCover(
                                        mangaId: manga.identifier,
                                        coverUrl: coverImage
                                    )
                                    setCover(url: coverImage)
                                }
                            } label: {
                                Label(NSLocalizedString("SET_COVER_IMAGE"), systemImage: "book.closed")
                            }
                        }
                        // todo: share sheet doesn't work on ipads
//                        Button {
//                            Task {
//                                let image = try await loadImage(url: url)
//                                showShareSheet(image: image)
//                            }
//                        } label: {
//                            Label(NSLocalizedString("SHARE"), systemImage: "square.and.arrow.up")
//                        }
                    }
                }
                .padding(16)
            Spacer()
        }
    }

    func loadCovers() async {
        guard let source, source.features.providesAlternateCovers else { return }
        withAnimation {
            error = nil
        }
        do {
            let result = try await source.getAlternateCovers(manga: manga)
            alternateCovers = result.unique()
        } catch {
            withAnimation {
                self.error = error
            }
        }
    }

    func loadImage(url: URL) async throws -> UIImage {
        try await ImagePipeline.shared.image(for: url)
    }

    func setCover(url: String, original: Bool = false) {
        if manga.cover == url {
            // make the image view refresh with a unique url
            manga.cover = url + "?edited=\(Date().timeIntervalSince1970)"
        } else {
            manga.cover = url
        }
        withAnimation {
            hasEditedCover = !original
        }
        NotificationCenter.default.post(name: .updateMangaDetails, object: manga)
    }
}
