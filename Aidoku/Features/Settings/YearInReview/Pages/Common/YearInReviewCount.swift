//
//  YearInReviewCount.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

// helper to animate in numbers by counting up

struct YearInReviewCount: View {
    let value: Int
    let isRevealed: Bool
    let format: (Int) -> Text

    @State private var displayedValue: Int

    init(value: Int, isRevealed: Bool, format: @escaping (Int) -> Text) {
        self.value = value
        self.isRevealed = isRevealed
        self.format = format
        _displayedValue = State(initialValue: isRevealed ? value : 0)
    }

    var body: some View {
        // reserve space for full value then display using overlay so no content is shifted
        format(value)
            .hidden()
            .overlay(alignment: .leading) {
                format(displayedValue)
            }
            .monospacedDigit()
            .task(id: isRevealed) {
                guard isRevealed else { return }
                defer { displayedValue = value }
                guard displayedValue != value else { return }

                let duration = 0.2 + log10(Double(max(value, 0)) + 1) * 0.25
                await YearInReviewAnimation.animate(duration: duration) { progress in
                    displayedValue = Int((Double(value) * progress).rounded())
                }
            }
    }
}
