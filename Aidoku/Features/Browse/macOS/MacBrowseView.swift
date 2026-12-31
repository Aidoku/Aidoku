//
//  MacBrowseView.swift
//  Aidoku (macOS)
//
//  SwiftUI replacement for BrowseViewController on macOS, built on the shared
//  BrowseViewModel: available updates, pinned and installed sources, search, pin /
//  enable / uninstall, and the shared AddSourceView sheet.
//

#if os(macOS)
import AidokuRunner
import Combine
import SwiftUI

@MainActor
final class MacBrowseStore: ObservableObject {
    let viewModel = BrowseViewModel()

    @Published private(set) var updates: [SourceInfo] = []
    @Published private(set) var pinned: [SourceInfo] = []
    @Published private(set) var installed: [SourceInfo] = []
    @Published private(set) var isRefreshing = false
    @Published var query = "" {
        didSet {
            viewModel.search(query: query.isEmpty ? nil : query)
            publish()
        }
    }

    private var cancellables: Set<AnyCancellable> = []
    private var started = false

    init() {
        // same observers as BrowseViewController.observe()
        NotificationCenter.default.publisher(for: .updateSourceList)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reloadInstalled() }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .updateSourceLists)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reloadExternal(reload: false) }
            }
            .store(in: &cancellables)
    }

    func start() async {
        guard !started else { return }
        started = true
        await SourceManager.shared.waitForSourcesLoad()
        await reloadInstalled()
        await reloadExternal(reload: false)
    }

    func reloadInstalled() async {
        await viewModel.loadInstalledSources()
        await viewModel.loadPinnedSources()
        viewModel.loadUpdates()
        if !query.isEmpty {
            viewModel.search(query: query)
        }
        publish()
    }

    func reloadExternal(reload: Bool) async {
        isRefreshing = true
        await viewModel.loadExternalSources(reload: reload)
        viewModel.loadUpdates()
        isRefreshing = false
        publish()
    }

    private func publish() {
        updates = viewModel.updatesSources
        pinned = viewModel.pinnedSources
        installed = viewModel.installedSources
        AppSettings.browse.updateCount.set(updates.count)
    }

    var externalSources: [ExternalSourceInfo] { viewModel.unfilteredExternalSources }

    func update(_ info: SourceInfo) async -> Bool {
        guard let url = info.externalInfo?.fileURL else { return false }
        return await SourceManager.shared.importSource(from: url) != nil
    }

    func uninstall(_ info: SourceInfo) async {
        if info.sourceId == LocalSourceRunner.sourceKey {
            await LocalFileManager.shared.removeAllLocalFiles()
        }
        await SourceManager.shared.remove(sourceKey: info.sourceId, skipUpdateNotification: true)
        await reloadInstalled()
    }

    func movePinned(from source: IndexSet, to destination: Int) {
        var keys = pinned.map(\.sourceId)
        keys.move(fromOffsets: source, toOffset: destination)
        AppSettings.browse.pinnedList.set(keys)
        Task { await reloadInstalled() }
    }
}

struct MacBrowseView: View {
    @StateObject private var store = MacBrowseStore()
    @EnvironmentObject private var path: NavigationCoordinator

    @State private var showAddSource = false
    @State private var pendingUninstall: SourceInfo?
    @State private var updating: Set<String> = []
    @State private var failedUpdates: Set<String> = []

    var body: some View {
        List {
            if !store.updates.isEmpty {
                Section(NSLocalizedString("UPDATES")) {
                    ForEach(store.updates, id: \.sourceId) { info in
                        row(info, isUpdate: true)
                    }
                }
            }
            if !store.pinned.isEmpty {
                Section(NSLocalizedString("PINNED")) {
                    ForEach(store.pinned, id: \.sourceId) { info in
                        row(info, isUpdate: false)
                    }
                    .onMove { store.movePinned(from: $0, to: $1) }
                }
            }
            if !store.installed.isEmpty {
                Section(NSLocalizedString("INSTALLED")) {
                    ForEach(store.installed, id: \.sourceId) { info in
                        row(info, isUpdate: false)
                    }
                }
            }
        }
        .listStyle(.inset)
        .overlay {
            if store.pinned.isEmpty && store.installed.isEmpty && store.updates.isEmpty {
                if store.query.isEmpty {
                    ContentUnavailableView {
                        Label(NSLocalizedString("BROWSE_NO_SOURCES"), systemImage: "globe")
                    } description: {
                        Text(NSLocalizedString("BROWSE_NO_SOURCES_TEXT_NEW"))
                    } actions: {
                        Button(NSLocalizedString("ADD_SOURCE")) { showAddSource = true }
                    }
                } else {
                    ContentUnavailableView.search(text: store.query)
                }
            }
        }
        .searchable(text: $store.query, prompt: NSLocalizedString("SEARCH"))
        .navigationTitle(NSLocalizedString("BROWSE"))
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await store.reloadExternal(reload: true) }
                } label: {
                    Label(NSLocalizedString("REFRESH"), systemImage: "arrow.clockwise")
                }
                .disabled(store.isRefreshing)

                Button {
                    showAddSource = true
                } label: {
                    Label(NSLocalizedString("ADD_SOURCE"), systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            }
        }
        .sheet(isPresented: $showAddSource) {
            AddSourceView(externalSources: store.externalSources)
                .environmentObject(path)
                .frame(minWidth: 420, idealWidth: 620, minHeight: 420, idealHeight: 720)
        }
        .confirmationDialog(
            NSLocalizedString(pendingUninstall?.sourceId == LocalSourceRunner.sourceKey ? "REMOVE_LOCAL_SOURCE" : "UNINSTALL"),
            isPresented: Binding(get: { pendingUninstall != nil }, set: { if !$0 { pendingUninstall = nil } }),
            presenting: pendingUninstall
        ) { info in
            Button(NSLocalizedString("UNINSTALL"), role: .destructive) {
                Task { await store.uninstall(info) }
            }
        } message: { info in
            if info.sourceId == LocalSourceRunner.sourceKey {
                Text(NSLocalizedString("REMOVE_LOCAL_SOURCE_TEXT"))
            } else {
                Text(info.name)
            }
        }
        .task { await store.start() }
    }

    @ViewBuilder
    private func row(_ info: SourceInfo, isUpdate: Bool) -> some View {
        let content = HStack(spacing: 12) {
            SourceIconView(sourceId: info.sourceId, imageUrl: info.iconUrl, iconSize: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(info.name)
                        .lineLimit(1)
                    Text("v\(info.version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if info.contentRating == .primarilyNsfw {
                        Text("18+")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary.opacity(0.5)))
                    }
                }
                Text(SourceLanguage.displayName(for: SourceLanguage.primaryCode(for: info.languages)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isUpdate {
                updateButton(info)
            } else if info.external && info.externalInfo == nil {
                // installed from a source list that is no longer added
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .help(NSLocalizedString("MISSING_SOURCE_LIST_INFO"))
            }
        }
        .opacity(info.disabled ? 0.45 : 1)
        .contentShape(Rectangle())

        if isUpdate {
            content
        } else {
            // a tap gesture rather than a disabled Button, so disabled sources keep their
            // context menu (to re-enable them)
            content
                .onTapGesture { open(info) }
                .contextMenu { contextMenu(info) }
        }
    }

    private func updateButton(_ info: SourceInfo) -> some View {
        Button {
            updating.insert(info.sourceId)
            failedUpdates.remove(info.sourceId)
            Task {
                let success = await store.update(info)
                updating.remove(info.sourceId)
                if !success {
                    failedUpdates.insert(info.sourceId)
                }
            }
        } label: {
            if updating.contains(info.sourceId) {
                ProgressView().controlSize(.small)
            } else if failedUpdates.contains(info.sourceId) {
                Image(systemName: "exclamationmark.circle")
            } else {
                Text(NSLocalizedString("BUTTON_UPDATE"))
                    .font(.caption.weight(.semibold))
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .disabled(updating.contains(info.sourceId))
    }

    @ViewBuilder
    private func contextMenu(_ info: SourceInfo) -> some View {
        let isPinned = store.pinned.contains { $0.sourceId == info.sourceId }
        Button {
            if isPinned {
                SourceManager.shared.unpin(sourceKey: info.sourceId)
            } else {
                SourceManager.shared.pin(sourceKey: info.sourceId)
            }
        } label: {
            Label(NSLocalizedString(isPinned ? "UNPIN" : "PIN"), systemImage: isPinned ? "pin.slash" : "pin")
        }
        Button {
            Task {
                if info.disabled {
                    await SourceManager.shared.enable(sourceKey: info.sourceId)
                } else {
                    await SourceManager.shared.disable(sourceKey: info.sourceId)
                }
            }
        } label: {
            Label(NSLocalizedString(info.disabled ? "ENABLE" : "DISABLE"), systemImage: info.disabled ? "play" : "pause")
        }
        Divider()
        Button(role: .destructive) {
            pendingUninstall = info
        } label: {
            Label(NSLocalizedString("UNINSTALL"), systemImage: "trash")
        }
    }

    private func open(_ info: SourceInfo) {
        guard !info.disabled, let source = SourceManager.shared.store.source(for: info.sourceId) else { return }
        path.push(MacSourceView(source: source), title: info.name)
    }
}
#endif
