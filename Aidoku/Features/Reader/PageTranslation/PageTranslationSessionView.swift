//
//  PageTranslationSessionView.swift
//  Aidoku
//
//  Created by atakan72 on 12/12/26.
//

import SwiftUI
import Translation

/// Provides a translation session to `PageTranslator` while the reader is shown.
@available(iOS 18.0, *)
struct PageTranslationSessionView: View {
    let source: Locale.Language
    let target: Locale.Language

    var body: some View {
        Color.clear
            .translationTask(source: source, target: target) { session in
                await PageTranslator.shared.serve(session)
            }
            .onDisappear {
                // not when it's replaced for another chapter's language, which may already be translated ahead
                let translator = PageTranslator.shared
                if translator.source == source, translator.target == target {
                    translator.stopTranslatingAhead()
                }
            }
    }
}
