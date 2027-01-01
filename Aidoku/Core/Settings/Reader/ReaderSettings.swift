//
//  ReaderSettings.swift
//  Aidoku
//
//  Created by skitty on 8/29/26.
//

struct ReaderSettings: Sendable {
    var keys: [any SettingsDefault] {
        [
            autoScrollPosition,
            upscaleQuality,
            translatePages,
            translationLanguage,
            translateChapterAhead
        ]
    }

    // todo: move reader settings here

    let autoScrollPosition = SettingsKey<AutoScrollPosition>("Reader.autoScrollPosition", default: .right)
    let upscaleQuality = SettingsKey<UpscaleQuality>("Reader.upscaleQuality", default: .fast)
    let translatePages = SettingsKey<Bool>("Reader.translatePages", default: false, requires: {
        if #unavailable(iOS 18.0) {
            return false
        }
        return nil
    })
    // the language to translate pages into (empty: the app's language)
    let translationLanguage = SettingsKey<String>("Reader.translationLanguage", default: "")
    // translates the pages of the chapter being read in order, so they're ready when shown
    let translateChapterAhead = SettingsKey<Bool>("Reader.translateChapterAhead", default: false)
}
