//
//  MacCategorySelectView.swift
//  Aidoku (macOS)
//
//  SwiftUI replacement for the UIKit CategorySelectViewController.
//

#if os(macOS)
import AidokuRunner
import SwiftUI

struct MacCategorySelectView: View {
    let manga: AidokuRunner.Manga

    @State private var categories: [String] = []
    @State private var selected: Set<String> = []
    @State private var loaded = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(NSLocalizedString("CATEGORIES"))
                .font(.headline)
                .padding()
            if loaded && categories.isEmpty {
                ContentUnavailableView(NSLocalizedString("CATEGORIES"), systemImage: "folder")
            } else {
                List(categories, id: \.self) { category in
                    Toggle(category, isOn: Binding(
                        get: { selected.contains(category) },
                        set: { isOn in
                            if isOn {
                                selected.insert(category)
                            } else {
                                selected.remove(category)
                            }
                        }
                    ))
                }
            }
            HStack {
                Spacer()
                Button(NSLocalizedString("CANCEL"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(NSLocalizedString("DONE")) { save() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(minWidth: 320, idealWidth: 360, minHeight: 300, idealHeight: 420)
        .task { await load() }
    }

    private func load() async {
        let manga = manga
        let (categories, selected) = await CoreDataManager.shared.container.performBackgroundTask { context in
            let categories = CoreDataManager.shared.getCategoryTitles(context: context)
            let inLibrary = CoreDataManager.shared.hasLibraryManga(mangaId: manga.identifier, context: context)
            let selected: [String] = inLibrary
                ? CoreDataManager.shared.getCategories(mangaId: manga.identifier, context: context).compactMap { $0.title }
                : []
            return (categories, selected)
        }
        self.categories = categories
        self.selected = Set(selected)
        loaded = true
    }

    private func save() {
        let manga = manga
        // keep the user's category order
        let selected = categories.filter { self.selected.contains($0) }
        dismiss()
        Task {
            let inLibrary = await CoreDataManager.shared.container.performBackgroundTask { context in
                CoreDataManager.shared.hasLibraryManga(mangaId: manga.identifier, context: context)
            }
            if !inLibrary {
                await MangaManager.shared.addToLibrary(
                    manga: manga,
                    chapters: manga.chapters ?? [],
                    fetchMangaDetails: true
                )
            }
            await MangaManager.shared.setCategories(mangaId: manga.identifier, categories: selected)
        }
    }
}
#endif
