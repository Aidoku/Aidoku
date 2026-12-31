//
//  MacReaderView.swift
//  Aidoku (macOS)
//
//  Native macOS reader (SwiftUI). The iOS reader (ReaderViewController + Texture) is
//  UIKit-only and stays untouched; this reader shares its page loading view model,
//  page processors, history tracking and reader settings keys.
//
//  - Paged mode (rtl / ltr / vertical): one page, or a two-page spread when the
//    window is landscape-shaped (Reader.pagedPageLayout = auto) or forced (double).
//  - Strip mode (webtoon / continuous): a vertical scroll of pages fit to width.
//  - Opens in its own window; fullscreen (immersive) uses NSWindow's native toggle.
//

#if os(macOS)
import AidokuRunner
import AppKit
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

/// Content of a reader window: looks up the session the window was opened for.
struct MacReaderWindow: View {
    static let sceneID = "reader"

    let sessionID: UUID?

    @EnvironmentObject private var appDelegate: AppDelegate
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        if let sessionID, let session = appDelegate.readerSessions[sessionID] {
            ZStack {
                MacReaderView(
                    source: session.source,
                    manga: session.manga,
                    chapter: session.chapter,
                    startPage: session.startPage,
                    onClose: { dismissWindow() }
                )
                .id(session.id)
            }
            .frame(minWidth: 360, minHeight: 360)
            .onDisappear {
                appDelegate.closeReader(id: sessionID)
            }
        } else {
            // e.g. a stale window id; reader sessions are not restorable
            ContentUnavailableView(NSLocalizedString("MAC_NOT_YET_AVAILABLE"), systemImage: "book.closed")
                .task { dismissWindow() }
        }
    }
}

struct MacReaderView: View {
    @StateObject private var model: MacReaderModel
    private let onClose: @MainActor () -> Void

    /// Paged mode position: 0 = previous-chapter page, 1...n = pages, n + 1 = next-chapter page.
    @State private var pagedIndex = 1
    @State private var stripPosition = ScrollPosition(idType: Int.self)
    @State private var stripOffset: CGFloat = 0
    @State private var viewportSize: CGSize = .zero
    @State private var sliderValue: Double = 1
    @State private var isScrubbing = false
    @State private var controlsVisible = true
    @State private var showChapterList = false
    @State private var zoom: CGFloat = 1
    @State private var isFullScreen = false
    @FocusState private var focused: Bool

    @AppStorage("Reader.backgroundColor") private var backgroundSetting = "black"
    @AppStorage("Reader.pagedPageLayout") private var pageLayout = "auto"
    @AppStorage("Reader.pagesToPreload") private var pagesToPreload = 2
    @AppStorage("Reader.pillarbox") private var pillarbox = false
    @AppStorage("Reader.pillarboxAmount") private var pillarboxAmount: Double = 15
    @AppStorage("Reader.mac.stripLimitWidth") private var stripLimitWidth = true
    @Environment(\.colorScheme) private var colorScheme

    init(
        source: AidokuRunner.Source?,
        manga: AidokuRunner.Manga,
        chapter: AidokuRunner.Chapter,
        startPage: Int? = nil,
        onClose: @escaping @MainActor () -> Void = { UIApplication.shared.appDelegate?.closeReader() }
    ) {
        _model = StateObject(wrappedValue: MacReaderModel(
            source: source,
            manga: manga,
            chapter: chapter,
            startPage: startPage
        ))
        self.onClose = onClose
    }

    var body: some View {
        ZStack {
            backgroundColor.ignoresSafeArea()
            content
            if controlsVisible && model.loadState == .loaded && model.totalPages > 0 {
                VStack {
                    Spacer()
                    bottomBar
                }
                .transition(.opacity)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewportSize = $0 }
        .navigationTitle(model.title)
        .navigationSubtitle(model.subtitle ?? "")
        .toolbar { toolbarContent }
        .toolbar(controlsVisible || isFullScreen ? .automatic : .hidden, for: .windowToolbar)
        .animation(.easeInOut(duration: 0.15), value: controlsVisible)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .down, action: handleKey)
        .task {
            focused = true
            UIApplication.shared.isIdleTimerDisabled = true
            await model.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            let model = model
            Task { await model.finish() }
        }
        .onChange(of: model.pendingJump) { _, page in
            guard let page else { return }
            jump(to: page, animated: false)
            model.pendingJump = nil
        }
        .onChange(of: model.currentPage) { _, page in
            if !isScrubbing {
                sliderValue = Double(page)
            }
            prefetch(around: page)
        }
        .onChange(of: model.layoutMode) {
            // keep the reading position when switching between paged and strip
            let page = model.currentPage
            DispatchQueue.main.async { jump(to: page, animated: false) }
        }
        .onChange(of: spreadEnabled) {
            pagedIndex = spreadStart(for: max(1, min(pagedIndex, model.totalPages)))
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            isFullScreen = false
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch model.loadState {
            case .loading:
                ProgressView()
                    .controlSize(.large)
                    .tint(foregroundColor)
            case .failed:
                ContentUnavailableView {
                    Label(model.title, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(NSLocalizedString("MAC_READER_LOAD_FAILED"))
                } actions: {
                    Button(NSLocalizedString("RETRY")) {
                        Task { await model.retry() }
                    }
                }
                .foregroundStyle(foregroundColor)
            case .loaded:
                switch model.layoutMode {
                    case .paged: pagedContent
                    case .strip: stripContent
                }
        }
    }

    // MARK: Paged

    private var spreadEnabled: Bool {
        guard model.readingMode != .vertical else { return false }
        switch pageLayout {
            case "double": return true
            case "single": return false
            default: return viewportSize.width > viewportSize.height * 1.1
        }
    }

    /// Spreads isolate the first page (usually the cover), then pair 2-3, 4-5, ...
    private func spreadStart(for page: Int) -> Int {
        guard spreadEnabled, page > 1 else { return page }
        return page - (page % 2 == 1 ? 1 : 0)
    }

    private func spreadPages(at index: Int) -> [Int] {
        guard index >= 1, index <= model.totalPages else { return [] }
        guard spreadEnabled, index > 1, index + 1 <= model.totalPages else { return [index] }
        // keep wide (already double) pages and text pages on their own
        let pair = [index, index + 1]
        if pair.contains(where: { isWide(page: $0) || model.pages[$0 - 1].isTextPage }) {
            return [index]
        }
        return pair
    }

    private func isWide(page: Int) -> Bool {
        guard
            let page = model.pages[safe: page - 1],
            case .image(let image) = model.pageLoader.cached(page)
        else { return false }
        return image.size.width > image.size.height
    }

    private var pagedContent: some View {
        let pages = spreadPages(at: pagedIndex)
        let ordered = model.readingMode == .rtl ? pages.reversed() : pages
        return ZStack {
            if pagedIndex <= 0 {
                chapterTransition(next: false)
            } else if pagedIndex > model.totalPages {
                chapterTransition(next: true)
            } else {
                HStack(spacing: 0) {
                    ForEach(ordered, id: \.self) { number in
                        MacReaderPageView(page: model.pages[number - 1], loader: model.pageLoader, tint: foregroundColor)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment(for: number, in: ordered))
                    }
                }
                .scaleEffect(zoom)
                .gesture(
                    MagnifyGesture()
                        .onChanged { zoom = max(1, min($0.magnification, 5)) }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.easeOut(duration: 0.2)) { zoom = zoom > 1 ? 1 : 2 }
                }
            }
            tapZones
        }
        .id(pagedIndex)
        .onChange(of: pagedIndex) { _, index in
            zoom = 1
            let pages = spreadPages(at: index)
            if let first = pages.first, let last = pages.last {
                model.setCurrentPages(first...last)
            }
        }
    }

    /// Spread halves meet in the middle of the window.
    private func alignment(for page: Int, in ordered: [Int]) -> Alignment {
        guard ordered.count == 2 else { return .center }
        return page == ordered.first ? .trailing : .leading
    }

    /// Click the left/right third of the window to turn pages, the middle to toggle controls.
    private var tapZones: some View {
        HStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .frame(maxWidth: .infinity)
                .onTapGesture { model.readingMode == .rtl ? nextPage() : previousPage() }
            Color.clear
                .contentShape(Rectangle())
                .frame(maxWidth: .infinity)
                .onTapGesture { controlsVisible.toggle() }
            Color.clear
                .contentShape(Rectangle())
                .frame(maxWidth: .infinity)
                .onTapGesture { model.readingMode == .rtl ? previousPage() : nextPage() }
        }
        .allowsHitTesting(zoom == 1)
    }

    private func nextPage() {
        switch model.layoutMode {
            case .paged:
                if pagedIndex > model.totalPages {
                    model.goToNextChapter()
                } else {
                    let step = max(1, spreadPages(at: pagedIndex).count)
                    pagedIndex = min(pagedIndex + step, model.totalPages + 1)
                }
            case .strip:
                scrollStrip(by: viewportSize.height * 0.9)
        }
    }

    private func previousPage() {
        switch model.layoutMode {
            case .paged:
                if pagedIndex <= 0 {
                    model.goToPreviousChapter()
                } else if pagedIndex == 1 {
                    pagedIndex = 0
                } else {
                    pagedIndex = spreadStart(for: pagedIndex - 1)
                }
            case .strip:
                scrollStrip(by: -viewportSize.height * 0.9)
        }
    }

    // MARK: Strip

    private var stripWidth: CGFloat {
        var width = viewportSize.width
        if pillarbox {
            width *= 1 - 2 * min(max(pillarboxAmount, 0), 45) / 100
        }
        if stripLimitWidth {
            // webtoon art is ~800px wide; a full-width strip in a wide window is unreadably tall
            width = min(width, max(480, viewportSize.height * 0.8))
        }
        return max(1, width)
    }

    private var stripContent: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                chapterTransition(next: false)
                    .frame(height: max(200, viewportSize.height * 0.4))
                    .id(0)
                // ids are 1-based page numbers (0 / n + 1 are the chapter transitions);
                // the ForEach identity is what scroll targeting uses, so it must be the page number
                ForEach(1...max(1, model.totalPages), id: \.self) { number in
                    if let page = model.pages[safe: number - 1] {
                        MacReaderPageView(page: page, loader: model.pageLoader, tint: foregroundColor, fitWidth: stripWidth)
                            .frame(width: stripWidth)
                    }
                }
                chapterTransition(next: true)
                    .frame(height: max(240, viewportSize.height * 0.5))
                    .id(model.totalPages + 1)
            }
            .frame(maxWidth: .infinity)
            .scrollTargetLayout()
        }
        .scrollPosition($stripPosition)
        .scrollIndicators(.automatic)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
            stripOffset = offset
        }
        .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.2) { ids in
            let pages = ids.filter { $0 >= 1 && $0 <= model.totalPages }
            if let first = pages.min(), let last = pages.max() {
                model.setCurrentPages(first...last)
            }
        }
        .onTapGesture { controlsVisible.toggle() }
        .id(model.chapter.key)
    }

    private func scrollStrip(by delta: CGFloat) {
        withAnimation(.easeOut(duration: 0.2)) {
            stripPosition.scrollTo(y: max(0, stripOffset + delta))
        }
    }

    // MARK: Navigation

    private func jump(to page: Int, animated: Bool) {
        let page = max(1, min(page, model.totalPages))
        switch model.layoutMode {
            case .paged:
                let index = spreadStart(for: page)
                if index == pagedIndex {
                    let pages = spreadPages(at: index)
                    if let first = pages.first, let last = pages.last {
                        model.setCurrentPages(first...last)
                    }
                }
                pagedIndex = index
            case .strip:
                if animated {
                    withAnimation { stripPosition.scrollTo(id: page, anchor: .top) }
                } else {
                    stripPosition.scrollTo(id: page, anchor: .top)
                }
        }
        sliderValue = Double(page)
    }

    private func prefetch(around page: Int) {
        let count = max(1, pagesToPreload) + (spreadEnabled ? 2 : 0)
        let range = page..<min(model.totalPages, page + count + 1)
        model.pageLoader.prefetch(range.compactMap { model.pages[safe: $0] })
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let isStrip = model.layoutMode == .strip
        let forwardIsLeft = model.readingMode == .rtl
        switch press.key {
            case .rightArrow:
                if isStrip { model.goToNextChapter() } else if forwardIsLeft { previousPage() } else { nextPage() }
            case .leftArrow:
                if isStrip { model.goToPreviousChapter() } else if forwardIsLeft { nextPage() } else { previousPage() }
            case .downArrow:
                if isStrip { scrollStrip(by: 120) } else { nextPage() }
            case .upArrow:
                if isStrip { scrollStrip(by: -120) } else { previousPage() }
            case .space:
                press.modifiers.contains(.shift) ? previousPage() : nextPage()
            case .pageDown:
                nextPage()
            case .pageUp:
                previousPage()
            case .home:
                jump(to: 1, animated: true)
            case .end:
                jump(to: model.totalPages, animated: true)
            case .escape:
                if isFullScreen {
                    toggleFullScreen()
                } else {
                    onClose()
                }
            case .tab:
                controlsVisible.toggle()
            default:
                switch press.characters {
                    case "f": toggleFullScreen()
                    case "]": model.goToNextChapter()
                    case "[": model.goToPreviousChapter()
                    default: return .ignored
                }
        }
        return .handled
    }

    private func toggleFullScreen() {
        (NSApp.keyWindow ?? NSApp.mainWindow)?.toggleFullScreen(nil)
    }

    // MARK: Chapter transitions

    private func chapterTransition(next: Bool) -> some View {
        let target = next ? model.nextChapter() : model.previousChapter()
        return VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text(NSLocalizedString(next ? "FINISHED_COLON" : "CURRENT_COLON"))
                    .font(.subheadline)
                    .foregroundStyle(foregroundColor.opacity(0.6))
                Text(model.chapter.formattedTitle())
                    .font(.headline)
            }
            if let target {
                VStack(spacing: 4) {
                    Text(NSLocalizedString(next ? "NEXT_COLON" : "PREVIOUS_COLON"))
                        .font(.subheadline)
                        .foregroundStyle(foregroundColor.opacity(0.6))
                    Text(target.formattedTitle())
                        .font(.headline)
                }
                Button {
                    next ? model.goToNextChapter() : model.goToPreviousChapter()
                } label: {
                    Label(
                        target.formattedTitle(),
                        systemImage: next ? "arrow.down.circle" : "arrow.up.circle"
                    )
                }
                .buttonStyle(.borderedProminent)
            } else {
                Text(NSLocalizedString(next ? "NO_NEXT_CHAPTER" : "NO_PREVIOUS_CHAPTER"))
                    .font(.subheadline)
                    .foregroundStyle(foregroundColor.opacity(0.6))
            }
        }
        .foregroundStyle(foregroundColor)
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Controls

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button {
                model.readingMode == .rtl ? model.goToNextChapter() : model.goToPreviousChapter()
            } label: {
                Image(systemName: "backward.end.fill")
            }
            .disabled((model.readingMode == .rtl ? model.nextChapter() : model.previousChapter()) == nil)

            if model.totalPages > 1 {
                // no `step:` -- on macOS it draws a tick per page; values are rounded instead
                Slider(
                    value: $sliderValue,
                    in: 1...Double(model.totalPages)
                ) { editing in
                    isScrubbing = editing
                    if !editing {
                        jump(to: Int(sliderValue.rounded()), animated: false)
                    }
                }
                // right-to-left readers scrub from the right, like the page order
                .environment(\.layoutDirection, model.readingMode == .rtl ? .rightToLeft : .leftToRight)
            } else {
                Spacer()
            }

            Text("\(Int(sliderValue.rounded())) / \(model.totalPages)")
                .monospacedDigit()
                .font(.callout)
                .frame(minWidth: 64)

            Button {
                model.readingMode == .rtl ? model.goToPreviousChapter() : model.goToNextChapter()
            } label: {
                Image(systemName: "forward.end.fill")
            }
            .disabled((model.readingMode == .rtl ? model.previousChapter() : model.nextChapter()) == nil)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        // dark scrim keeps the controls legible over any page; glass on top for the system look
        .foregroundStyle(.white)
        .background(Color.black.opacity(0.55), in: .capsule)
        .glassEffect(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: 640)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button(NSLocalizedString("CLOSE_READER"), systemImage: "xmark") {
                onClose()
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button(NSLocalizedString("CHAPTERS"), systemImage: "list.bullet") {
                showChapterList.toggle()
            }
            .popover(isPresented: $showChapterList, arrowEdge: .bottom) {
                MacReaderChapterList(model: model) { showChapterList = false }
            }

            Menu(NSLocalizedString("READING_MODE"), systemImage: readingModeIcon) {
                Picker(NSLocalizedString("READING_MODE"), selection: Binding(
                    get: { model.readingModeSetting },
                    set: { model.setReadingMode($0) }
                )) {
                    Text(NSLocalizedString("DEFAULT")).tag("default")
                    Divider()
                    Text(NSLocalizedString("RTL")).tag("rtl")
                    Text(NSLocalizedString("LTR")).tag("ltr")
                    Text(NSLocalizedString("VERTICAL")).tag("vertical")
                    Text(NSLocalizedString("WEBTOON")).tag("webtoon")
                    Text(NSLocalizedString("CONTINUOUS_WITH_GAPS")).tag("continuous")
                }
                .pickerStyle(.inline)

                if model.layoutMode == .paged {
                    Picker(NSLocalizedString("PAGE_LAYOUT"), selection: $pageLayout) {
                        Text(NSLocalizedString("SINGLE_PAGE")).tag("single")
                        Text(NSLocalizedString("DOUBLE_PAGE")).tag("double")
                        Text(NSLocalizedString("AUTOMATIC")).tag("auto")
                    }
                } else {
                    Toggle(NSLocalizedString("MAC_READER_LIMIT_WIDTH"), isOn: $stripLimitWidth)
                }
            }

            Button(
                NSLocalizedString(isFullScreen ? "MAC_EXIT_FULL_SCREEN" : "MAC_ENTER_FULL_SCREEN"),
                systemImage: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
            ) {
                toggleFullScreen()
            }
        }
    }

    private var readingModeIcon: String {
        switch model.readingMode {
            case .rtl: "book.pages"
            case .ltr: "book.pages"
            case .vertical: "rectangle.portrait.arrowtriangle.2.outward"
            case .webtoon, .continuous: "scroll"
        }
    }

    // MARK: Colors

    private var backgroundColor: Color {
        switch backgroundSetting {
            case "white": .white
            case "black": .black
            default: Color(nsColor: .windowBackgroundColor)
        }
    }

    private var foregroundColor: Color {
        switch backgroundSetting {
            case "white": .black
            case "black": .white
            default: colorScheme == .dark ? .white : .black
        }
    }
}

// MARK: - Page

/// One reader page: loads through MacPageLoader and fits the available space.
private struct MacReaderPageView: View {
    let page: Page
    let loader: MacPageLoader
    let tint: Color
    /// When set (strip mode), the page sizes itself to this width at its natural aspect ratio.
    var fitWidth: CGFloat?

    @State private var content: MacPageContent?
    @State private var failed = false

    var body: some View {
        Group {
            switch content {
                case .image(let image):
                    let aspect = image.size.height > 0 ? image.size.width / image.size.height : 0.7
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(aspect, contentMode: .fit)
                        .if(fitWidth != nil) { $0.frame(height: (fitWidth ?? 0) / aspect) }
                case .text(let text):
                    ScrollView {
                        Text(text)
                            .font(.body)
                            .textSelection(.enabled)
                            .foregroundStyle(tint)
                            .frame(maxWidth: 680, alignment: .leading)
                            .padding(32)
                    }
                    .frame(maxWidth: .infinity)
                case nil:
                    placeholder
            }
        }
        .task(id: page.key) {
            await load()
        }
    }

    private var placeholder: some View {
        ZStack {
            if failed {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                    Button(NSLocalizedString("RETRY")) {
                        loader.invalidate(page)
                        Task { await load() }
                    }
                }
                .foregroundStyle(tint.opacity(0.7))
            } else {
                ProgressView()
                    .tint(tint)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fitWidth == nil ? .infinity : nil)
        .frame(height: fitWidth.map { $0 * 1.4 })
    }

    private func load() async {
        if let cached = loader.cached(page) {
            content = cached
            return
        }
        failed = false
        let result = await loader.load(page)
        guard !Task.isCancelled else { return }
        content = result
        failed = result == nil
    }
}

// MARK: - Chapter list

private struct MacReaderChapterList: View {
    @ObservedObject var model: MacReaderModel
    let dismiss: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            List(model.chapterList, id: \.key) { chapter in
                Button {
                    model.open(chapter: chapter)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(chapter.formattedTitle())
                                .lineLimit(1)
                            if let scanlators = chapter.scanlators, !scanlators.isEmpty {
                                Text(scanlators.joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        if chapter.key == model.chapter.key {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        } else if chapter.locked {
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id(chapter.key)
            }
            .frame(width: 320, height: 420)
            .onAppear {
                proxy.scrollTo(model.chapter.key, anchor: .center)
            }
        }
    }
}
#endif
