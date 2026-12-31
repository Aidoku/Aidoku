//
//  ReaderSettingsView.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 6/30/25.
//

import SwiftUI

struct ReaderSettingsView: View {
    let mangaId: MangaIdentifier
    let reader: ReaderViewController.Reader
    let chapterLanguage: String?
    let onClose: () -> Void

    @State private var sourceLanguageCodes: [String] = []
    @State private var sourceLanguageTitles: [String] = []
    @State private var translationConfig = PageTranslationConfig.current
    @State private var translationError: String?

    @State private var readingMode: ReadingMode?
    @State private var tapZones: DefaultTapZones
    @State private var lookupGestureLocksQuickActions: Bool
    @State private var lookupGestureLocksDoubleTap: Bool
    @StateObject private var downsampleImages = UserDefaultsBool(key: "Reader.downsampleImages")
    @StateObject private var upscaleImages = UserDefaultsBool(key: "Reader.upscaleImages")
    @StateObject private var splitWideImages = UserDefaultsBool(key: "Reader.splitWideImages")
    @StateObject private var dictionaryLookupEnabled = UserDefaultsBool(key: AppSettings.dictionary.enable.key)
    @StateObject private var dictionaryTextOverlayModeEnabled = UserDefaultsBool(key: AppSettings.dictionary.textOverlayMode.key)
    @StateObject private var restrictOCRLanguages = UserDefaultsBool(key: AppSettings.dictionary.restrictOCRLanguages.key)
    @StateObject private var autoScroll = UserDefaultsBool(key: "Reader.autoScroll")

    // All available font families on the system
    private static let availableFonts: [String] = {
        var fonts = UIFont.familyNames.sorted()
        // Add "System" at the beginning for the default SF font
        fonts.insert("System", at: 0)
        return fonts
    }()

    init(mangaId: MangaIdentifier, reader: ReaderViewController.Reader, chapterLanguage: String?, onClose: @escaping () -> Void) {
        self.mangaId = mangaId
        self.reader = reader
        self.chapterLanguage = chapterLanguage
        self.onClose = onClose

        self._readingMode = State(
            initialValue: UserDefaults.standard.string(forKey: "Reader.readingMode.\(mangaId)")
                .flatMap(ReadingMode.init)
        )
        self._tapZones = State(
            initialValue: UserDefaults.standard.string(forKey: "Reader.tapZones")
                .flatMap(DefaultTapZones.init) ?? .disabled
        )
        self._lookupGestureLocksQuickActions = State(
            initialValue: Self.lookupGestureLocksQuickActions(chapterLanguage: chapterLanguage)
        )
        self._lookupGestureLocksDoubleTap = State(
            initialValue: Self.lookupGestureLocksDoubleTap(chapterLanguage: chapterLanguage)
        )
    }

    var body: some View {
        PlatformNavigationStack {
            List {
                if reader != .text {
                    translationSection
                }

                generalSection

                if #available(iOS 18.0, *), reader != .text {
                    dictionarySection
                }

                Section {
                    NavigationLink(destination: TapZonesSelectView()) {
                        HStack {
                            Text(NSLocalizedString("TAP_ZONES"))
                            Spacer()
                            Text(tapZones.title)
                                .foregroundStyle(.secondary)
                        }
                    }

                    SettingView(
                        setting: .init(
                            key: "Reader.invertTapZones",
                            title: NSLocalizedString("INVERT_TAP_ZONES"),
                            value: .toggle(.init())
                        )
                    )

                    SettingView(
                        setting: .init(
                            key: "Reader.animatePageTransitions",
                            title: NSLocalizedString("ANIMATE_PAGE_TRANSITIONS"),
                            value: .toggle(.init())
                        )
                    )
                } header: {
                    Text(NSLocalizedString("TAP_ZONES"))
                }

                if reader == .text {
                    textSection
                } else {
                    if !downsampleImages.value {
                        Section {
                            SettingView(
                                setting: .init(
                                    key: "Reader.upscaleImages",
                                    title: String(format: NSLocalizedString("%@_EXPERIMENTAL"), NSLocalizedString("UPSCALE_IMAGES")),
                                    value: .toggle(.init())
                                )
                            )
                            if upscaleImages.value {
                                NavigationLink(destination: UpscaleModelListView()) {
                                    Text(NSLocalizedString("UPSCALING_MODELS"))
                                }
                                SettingView(
                                    setting: .init(
                                        key: "Reader.upscaleMaxHeight",
                                        title: NSLocalizedString("UPSCALE_MAX_IMAGE_HEIGHT"),
                                        value: .stepper(.init(
                                            minimumValue: 200,
                                            maximumValue: 4000,
                                            stepValue: 100
                                        ))
                                    )
                                )
                                SettingView(
                                    setting: .init(
                                        key: AppSettings.reader.upscaleQuality.key,
                                        title: NSLocalizedString("UPSCALE_QUALITY"),
                                        notification: .init(AppSettings.reader.upscaleQuality.key),
                                        value: .select(.init(
                                            values: ReaderSettings.UpscaleQuality.allCases.map(\.rawValue),
                                            titles: ReaderSettings.UpscaleQuality.allCases.map(\.title)
                                        ))
                                    )
                                )
                            }
                        } header: {
                            Text(NSLocalizedString("UPSCALING"))
                        } footer: {
                            if upscaleImages.value {
                                Text(NSLocalizedString("UPSCALE_MAX_IMAGE_HEIGHT_TEXT"))
                            }
                        }
                    }

                    if readingMode == .rtl || readingMode == .ltr || readingMode == .vertical || readingMode == nil {
                        pagedSection
                    }

                    if readingMode == .webtoon || readingMode == .continuous || readingMode == nil {
                        webtoonSection
                    }
                }
            }
            .animation(.default, value: downsampleImages.value)
            .animation(.default, value: upscaleImages.value)
            .animation(.default, value: splitWideImages.value)
            .navigationTitle(NSLocalizedString("READER_SETTINGS"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(action: onClose)
                }
            }
            .onAppear { translationConfig = .current }
            .onReceive(NotificationCenter.default.publisher(for: PageTranslationConfig.changed)) { _ in
                translationConfig = .current
                translationError = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: .readerReadingMode)) { _ in
                readingMode = UserDefaults.standard.string(forKey: "Reader.readingMode.\(mangaId)").flatMap(ReadingMode.init)
            }
            .onReceive(NotificationCenter.default.publisher(for: .readerTapZones)) { _ in
                tapZones = UserDefaults.standard.string(forKey: "Reader.tapZones").flatMap(DefaultTapZones.init) ?? .disabled
            }
            .task {
                guard sourceLanguageCodes.isEmpty else { return }

                var languageCodes = await SourceManager.shared.getSourceLanguages().sorted {
                    SourceLanguage.compare($0, $1) == .orderedAscending
                }

                // bring local language to top
                languageCodes.removeAll { $0 == Locale.current.languageCode || $0 == "multi" || $0 == "All" }
                if let code = Locale.current.languageCode {
                    languageCodes.insert(code, at: 0)
                }

                sourceLanguageCodes = languageCodes
                sourceLanguageTitles = languageCodes.map { SourceLanguage.displayName(for: $0) }
            }
        }
    }
}

extension ReaderSettingsView {
    private var translationSection: some View {
        let config = translationConfig
        let unavailable = config.provider == .shortcut || (try? config.validate()) == nil
        return Section {
            Toggle(NSLocalizedString("PAGE_TRANSLATION_AUTO"), isOn: Binding(
                get: { translationConfig.automaticallyTranslates },
                set: { enabled in
                    do {
                        try PageTranslationConfig.setAutomatic(enabled)
                    } catch {
                        translationError = error.localizedDescription
                    }
                }
            ))
            .accessibilityIdentifier("Reader.automaticTranslation")
            .disabled(unavailable && !config.automaticallyTranslates)
            NavigationLink(destination: PageTranslationSettings()) {
                HStack {
                    Label(NSLocalizedString("PAGE_TRANSLATION"), systemImage: "character.bubble")
                    Spacer()
                    Text(translationProviderTitle).foregroundStyle(.secondary)
                }
            }
        } footer: {
            if let translationError {
                Text(translationError).foregroundStyle(.red)
            } else if unavailable {
                Text(NSLocalizedString("PAGE_TRANSLATION_AUTO_SETUP"))
            } else {
                Text(NSLocalizedString(config.provider == .device ? "PAGE_TRANSLATION_AUTO_LOCAL" : "PAGE_TRANSLATION_AUTO_REMOTE"))
            }
        }
    }

    private var translationProviderTitle: String {
        switch translationConfig.provider {
            case .device: return NSLocalizedString("PAGE_TRANSLATION_DEVICE")
            case .chatGPT: return NSLocalizedString("PAGE_TRANSLATION_CHATGPT")
            case .gemini: return "Gemini API"
            case .api: return NSLocalizedString("PAGE_TRANSLATION_API")
            case .shortcut: return NSLocalizedString("PAGE_TRANSLATION_SHORTCUT")
        }
    }

    var generalSection: some View {
        Section(NSLocalizedString("GENERAL")) {
            if reader != .text {
                let readingModeKey = "Reader.readingMode.\(mangaId)"
                SettingView(
                    setting: .init(
                        key: readingModeKey,
                        title: NSLocalizedString("READING_MODE"),
                        notification: .init(readingModeKey),
                        value: .select(.init(
                            values: [
                                "default",
                                "auto",
                                "rtl",
                                "ltr",
                                "vertical",
                                "webtoon",
                                "continuous"
                            ],
                            titles: [
                                NSLocalizedString("DEFAULT"),
                                NSLocalizedString("AUTOMATIC"),
                                NSLocalizedString("RTL"),
                                NSLocalizedString("LTR"),
                                NSLocalizedString("VERTICAL"),
                                NSLocalizedString("WEBTOON"),
                                NSLocalizedString("CONTINUOUS_WITH_GAPS")
                            ]
                        ))
                    )
                )
            }
            SettingView(
                setting: .init(
                    key: "Reader.skipDuplicateChapters",
                    title: NSLocalizedString("SKIP_DUPLICATE_CHAPTERS"),
                    value: .toggle(.init())
                )
            )
            SettingView(
                setting: .init(
                    key: "Reader.markDuplicateChapters",
                    title: NSLocalizedString("MARK_DUPLICATE_CHAPTERS"),
                    value: .toggle(.init())
                )
            )
            if reader != .text {
                SettingView(
                    setting: .init(
                        key: "Reader.downsampleImages",
                        title: NSLocalizedString("DOWNSAMPLE_IMAGES"),
                        value: .toggle(.init())
                    )
                )
                SettingView(
                    setting: .init(
                        key: "Reader.cropBorders",
                        title: NSLocalizedString("CROP_BORDERS"),
                        value: .toggle(.init())
                    )
                )
                if lookupGestureLocksDoubleTap {
                    SettingView(
                        setting: .init(
                            key: "true",
                            title: NSLocalizedString("DISABLE_DOUBLE_TAP_ZOOM"),
                            requiresFalse: "true",
                            value: .toggle(.init(subtitle: NSLocalizedString("LOOKUP_GESTURE_LOCKS_DOUBLE_TAP"))))
                    )
                } else {
                    SettingView(
                        setting: .init(
                            key: "Reader.disableDoubleTap",
                            title: NSLocalizedString("DISABLE_DOUBLE_TAP_ZOOM"),
                            value: .toggle(.init())
                        )
                    )
                }
                if lookupGestureLocksQuickActions {
                    SettingView(
                        setting: .init(
                            key: "true",
                            title: NSLocalizedString("DISABLE_QUICK_ACTIONS"),
                            requiresFalse: "true",
                            value: .toggle(.init(subtitle: NSLocalizedString("LOOKUP_GESTURE_LOCKS_QUICK_ACTIONS")))
                        )
                    )
                } else {
                    SettingView(
                        setting: .init(
                            key: "Reader.disableQuickActions",
                            title: NSLocalizedString("DISABLE_QUICK_ACTIONS"),
                            value: .toggle(.init())
                        )
                    )
                }
                SettingView(
                    setting: .init(
                        key: "Reader.liveText",
                        title: NSLocalizedString("LIVE_TEXT"),
                        value: .toggle(.init())
                    )
                )
            }
            SettingView(
                setting: .init(
                    key: "Reader.hideBarsOnSwipe",
                    title: NSLocalizedString("HIDE_BARS_ON_SWIPE"),
                    value: .toggle(.init())
                )
            )
            if reader != .text {
                SettingView(
                    setting: .init(
                        key: "Reader.backgroundColor",
                        title: NSLocalizedString("READER_BG_COLOR"),
                        value: .select(.init(
                            values: ["system", "auto", "white", "black"],
                            titles: [
                                NSLocalizedString("READER_BG_COLOR_SYSTEM"),
                                NSLocalizedString("READER_BG_COLOR_AUTO"),
                                NSLocalizedString("READER_BG_COLOR_WHITE"),
                                NSLocalizedString("READER_BG_COLOR_BLACK")
                            ]
                        ))
                    )
                )
            }
            if UIDevice.current.userInterfaceIdiom != .pad {
                SettingView(
                    setting: .init(
                        key: "Reader.orientation",
                        title: NSLocalizedString("READER_ORIENTATION"),
                        notification: "Reader.orientation",
                        value: .select(.init(
                            values: ["device", "portrait", "landscape"],
                            titles: [
                                NSLocalizedString("FOLLOW_DEVICE"),
                                NSLocalizedString("PORTRAIT"),
                                NSLocalizedString("LANDSCAPE")
                            ]
                        ))
                    )
                )
            }
        }
    }

    @available(iOS 18.0, *)
    var dictionarySection: some View {
        Section {
            SettingView(
                setting: .init(
                    key: AppSettings.dictionary.enable.key,
                    title: NSLocalizedString("DICTIONARY_LOOKUP"),
                    value: .toggle(.init())
                ),
                onChange: { _ in updateLookupGestureLocks() }
            )
            if dictionaryLookupEnabled.value {
                NavigationLink(destination: DictionaryListView()) {
                    Text(NSLocalizedString("DICTIONARIES"))
                }
                SettingView(
                    setting: .init(
                        key: AppSettings.dictionary.lookupGesture.key,
                        title: NSLocalizedString("LOOKUP_GESTURE"),
                        value: .select(.init(
                            values: DictionarySettings.LookupGesture.allCases.map(\.rawValue),
                            titles: DictionarySettings.LookupGesture.allCases.map(\.title)
                        ))
                    ),
                    onChange: { _ in updateLookupGestureLocks() }
                )
                SettingView(
                    setting: .init(
                        key: AppSettings.dictionary.textOverlayMode.key,
                        title: String(format: NSLocalizedString("%@_EXPERIMENTAL"), NSLocalizedString("DICTIONARY_TEXT_OVERLAY_MODE")),
                        value: .toggle(.init(subtitle: NSLocalizedString("DICTIONARY_TEXT_OVERLAY_MODE_INFO")))
                    )
                )
                if dictionaryTextOverlayModeEnabled.value {
                    SettingView(
                        setting: .init(
                            key: AppSettings.dictionary.overlayPadding.key,
                            title: NSLocalizedString("DICTIONARY_OVERLAY_PADDING"),
                            value: .stepper(.init(
                                minimumValue: 0,
                                maximumValue: 10,
                                stepValue: 1
                            ))
                        )
                    )
                    SettingView(
                        setting: .init(
                            key: AppSettings.dictionary.overlayTextScaleMultiplier.key,
                            title: NSLocalizedString("DICTIONARY_OVERLAY_TEXT_SCALE"),
                            value: .stepper(.init(
                                minimumValue: 0.5,
                                maximumValue: 1.25,
                                stepValue: 0.05
                            ))
                        )
                    )
                }
                SettingView(
                    setting: .init(
                        key: AppSettings.dictionary.restrictOCRLanguages.key,
                        title: NSLocalizedString("DICTIONARY_RESTRICT_OCR_LANGUAGES"),
                        value: .toggle(.init())
                    )
                )
                if restrictOCRLanguages.value {
                    SettingView(
                        setting: .init(
                            key: AppSettings.dictionary.restrictedOCRLanguages.key,
                            title: NSLocalizedString("DICTIONARY_OCR_LANGUAGES"),
                            value: .multiselect(.init(
                                values: sourceLanguageCodes,
                                titles: sourceLanguageTitles
                            ))
                        )
                    )
                }
                SettingView(
                    setting: .init(
                        key: AppSettings.dictionary.displayMode.key,
                        title: NSLocalizedString("DISPLAY_MODE"),
                        value: .picker(.init(
                            values: DictionarySettings.DisplayMode.allCases.map(\.rawValue),
                            titles: DictionarySettings.DisplayMode.allCases.map(\.title)
                        ))
                    )
                )
                SettingView(
                    setting: .init(
                        key: AppSettings.dictionary.popupWidth.key,
                        title: NSLocalizedString("DICTIONARY_POPUP_WIDTH"),
                        requiresFalse: "\(AppSettings.dictionary.displayMode.key)==\(DictionarySettings.DisplayMode.fullWidth.rawValue)",
                        value: .stepper(.init(
                            minimumValue: 100,
                            maximumValue: 700,
                            stepValue: 10
                        ))
                    )
                )
                SettingView(
                    setting: .init(
                        key: AppSettings.dictionary.popupHeight.key,
                        title: NSLocalizedString("DICTIONARY_POPUP_HEIGHT"),
                        value: .stepper(.init(
                            minimumValue: 100,
                            maximumValue: 800,
                            stepValue: 10
                        ))
                    )
                )
            }
        } header: {
            Text(NSLocalizedString("DICTIONARY_LOOKUP"))
        }
    }

    var pagedSection: some View {
        Section(NSLocalizedString("PAGED")) {
            SettingView(
                setting: .init(
                    key: "Reader.pagesToPreload",
                    title: NSLocalizedString("PAGES_TO_PRELOAD"),
                    value: .stepper(.init(minimumValue: 1, maximumValue: 10))
                )
            )
            SettingView(
                setting: .init(
                    key: "Reader.pagedPageLayout",
                    title: NSLocalizedString("PAGE_LAYOUT"),
                    value: .select(.init(
                        values: ["single", "double", "auto"],
                        titles: [
                            NSLocalizedString("SINGLE_PAGE"),
                            NSLocalizedString("DOUBLE_PAGE"),
                            NSLocalizedString("AUTOMATIC")
                        ]
                    ))
                )
            )
            let pageOffsetKey = "Reader.pagedPageOffset.\(mangaId)"
            SettingView(
                setting: .init(
                    key: pageOffsetKey,
                    title: NSLocalizedString("PAGE_OFFSET"),
                    notification: .init(pageOffsetKey),
                    value: .toggle(.init())
                )
            )
            SettingView(
                setting: .init(
                    key: "Reader.splitWideImages",
                    title: NSLocalizedString("SPLIT_WIDE_IMAGES"),
                    notification: .init("Reader.splitWideImages"),
                    value: .toggle(.init())
                )
            )
            if splitWideImages.value {
                SettingView(
                    setting: .init(
                        key: "Reader.reverseSplitOrder",
                        title: NSLocalizedString("REVERSE_SPLIT_ORDER"),
                        notification: .init("Reader.reverseSplitOrder"),
                        value: .toggle(.init())
                    )
                )
            }
        }
    }

    var webtoonSection: some View {
        Section {
            SettingView(
                setting: .init(
                    key: "Reader.verticalInfiniteScroll",
                    title: NSLocalizedString("INFINITE_VERTICAL_SCROLL"),
                    value: .toggle(.init())
                )
            )
            SettingView(
                setting: .init(
                    key: "Reader.autoScroll",
                    title: NSLocalizedString("AUTO_SCROLL"),
                    notification: .init("Reader.autoScroll"),
                    value: .toggle(.init())
                )
            )
            if autoScroll.value {
                SettingView(
                    setting: .init(
                        key: "Reader.autoScrollSpeed",
                        title: NSLocalizedString("AUTO_SCROLL_SPEED"),
                        requires: "Reader.autoScroll",
                        value: .stepper(.init(minimumValue: 1, maximumValue: 10, stepValue: 1))
                    )
                )
                SettingView(
                    setting: .init(
                        key: AppSettings.reader.autoScrollPosition.key,
                        title: NSLocalizedString("AUTO_SCROLL_POSITION"),
                        requires: "Reader.autoScroll",
                        value: .select(.init(
                            values: ReaderSettings.AutoScrollPosition.allCases.map { $0.rawValue },
                            titles: ReaderSettings.AutoScrollPosition.allCases.map { $0.title }
                        ))
                    )
                )
            }
            SettingView(
                setting: .init(
                    key: "Reader.pillarbox",
                    title: NSLocalizedString("PILLARBOX"),
                    value: .toggle(.init())
                )
            )
            SettingView(
                setting: .init(
                    key: "Reader.pillarboxAmount",
                    title: NSLocalizedString("PILLARBOX_AMOUNT"),
                    requires: "Reader.pillarbox",
                    value: .stepper(.init(minimumValue: 5, maximumValue: 95, stepValue: 5))
                )
            )
            SettingView(
                setting: .init(
                    key: "Reader.pillarboxOrientation",
                    title: NSLocalizedString("PILLARBOX_ORIENTATION"),
                    requires: "Reader.pillarbox",
                    value: .select(.init(
                        values: ["both", "portrait", "landscape"],
                        titles: [
                            NSLocalizedString("BOTH"),
                            NSLocalizedString("PORTRAIT"),
                            NSLocalizedString("LANDSCAPE")
                        ]
                    ))
                )
            )
        } header: {
            Text(NSLocalizedString("WEBTOON"))
        } footer: {
            Text(NSLocalizedString("PILLARBOX_ORIENTATION_INFO"))
        }
    }

    @ContentBuilder
    var textSection: some View {
        let title = String(format: NSLocalizedString("%@_EXPERIMENTAL"), NSLocalizedString("TEXT_READER"))
        Section(title) {
            SettingView(
                setting: .init(
                    key: "Reader.textReaderStyle",
                    title: NSLocalizedString("TEXT_READER_STYLE"),
                    notification: .init("Reader.textReaderStyle"),
                    value: .select(.init(
                        values: ["paged", "scroll"],
                        titles: [
                            NSLocalizedString("TEXT_READER_PAGED"),
                            NSLocalizedString("TEXT_READER_SCROLL")
                        ]
                    ))
                )
            )
            SettingView(
                setting: .init(
                    key: "Reader.textFontFamily",
                    title: NSLocalizedString("TEXT_FONT_FAMILY"),
                    notification: .init("Reader.textFontFamily"),
                    value: .select(.init(values: Self.availableFonts))
                )
            )
            SettingView(
                setting: .init(
                    key: "Reader.textFontSize",
                    title: NSLocalizedString("TEXT_FONT_SIZE"),
                    notification: .init("Reader.textFontSize"),
                    value: .stepper(.init(minimumValue: 12, maximumValue: 32, stepValue: 2))
                )
            )
            SettingView(
                setting: .init(
                    key: "Reader.textLineSpacing",
                    title: NSLocalizedString("TEXT_LINE_SPACING"),
                    notification: .init("Reader.textLineSpacing"),
                    value: .stepper(.init(minimumValue: 0, maximumValue: 24, stepValue: 2))
                )
            )
            SettingView(
                setting: .init(
                    key: "Reader.textHorizontalPadding",
                    title: NSLocalizedString("TEXT_HORIZONTAL_PADDING"),
                    notification: .init("Reader.textHorizontalPadding"),
                    value: .stepper(.init(minimumValue: 8, maximumValue: 48, stepValue: 4))
                )
            )
            SettingView(
                setting: .init(
                    key: ReaderTextTheme.userDefaultsKey,
                    title: NSLocalizedString("TEXT_THEME"),
                    notification: .init(ReaderTextTheme.changeNotification),
                    value: .select(.init(
                        values: ReaderTextTheme.allCases.map(\.rawValue),
                        titles: ReaderTextTheme.allCases.map(\.title)
                    ))
                )
            )
            SettingView(
                setting: .init(
                    key: ReaderTextTheme.appearanceUserDefaultsKey,
                    title: NSLocalizedString("APPEARANCE"),
                    notification: .init(ReaderTextTheme.changeNotification),
                    value: .select(.init(
                        values: ["system", "light", "dark"],
                        titles: [
                            NSLocalizedString("READER_BG_COLOR_SYSTEM"),
                            NSLocalizedString("APPEARANCE_LIGHT"),
                            NSLocalizedString("APPEARANCE_DARK")
                        ]
                    ))
                )
            )
        }
    }
}

extension ReaderSettingsView {
    private static func lookupGestureLocksQuickActions(chapterLanguage: String?) -> Bool {
        AppSettings.dictionary.lookupGesture.get() == .longPress
            && AppSettings.dictionary.isOCREnabled(language: chapterLanguage)
    }

    private static func lookupGestureLocksDoubleTap(chapterLanguage: String?) -> Bool {
        AppSettings.dictionary.lookupGesture.get() == .singleTap
            && AppSettings.dictionary.isOCREnabled(language: chapterLanguage)
    }

    private func updateLookupGestureLocks() {
        lookupGestureLocksQuickActions = Self.lookupGestureLocksQuickActions(chapterLanguage: chapterLanguage)
        lookupGestureLocksDoubleTap = Self.lookupGestureLocksDoubleTap(chapterLanguage: chapterLanguage)
    }
}
