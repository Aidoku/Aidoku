//
//  YearInReviewFittedPage.swift
//  Aidoku
//
//  Created by skitty on 11/28/26.
//

import SwiftUI

// wrapper to automatically scale down content if it doesn't fit the available height
// makes handling e.g. landscape mode easier without having to do a separate layout (at the cost of looking a little worse)

struct YearInReviewFittedContent<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            content()
                .frame(width: geometry.size.width)
                .fixedSize(horizontal: false, vertical: true)
                .background {
                    GeometryReader { contentGeometry in
                        Color.clear.preference(key: ContentHeight.self, value: contentGeometry.size.height)
                    }
                }
                .scaleEffect(min(1, geometry.size.height / max(contentHeight, 1)))
                .frame(width: geometry.size.width, height: geometry.size.height)
                .onPreferenceChange(ContentHeight.self) {
                    contentHeight = $0
                }
        }
    }
}

private struct ContentHeight: PreferenceKey {
    static var defaultValue: CGFloat { 0 }

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
