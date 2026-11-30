//
//  YearInReviewBar.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

// animated progress bar

struct YearInReviewBar<Label: View>: View {
    let fraction: Double
    let color: Color
    let isRevealed: Bool
    let height: CGFloat
    let labelWidth: CGFloat
    let label: Label

    @State private var progress: Double

    init(
        fraction: Double,
        color: Color,
        isRevealed: Bool,
        height: CGFloat = 8,
        labelWidth: CGFloat = 0,
        @ViewBuilder label: () -> Label = { EmptyView() }
    ) {
        self.fraction = min(max(fraction, 0), 1)
        self.color = color
        self.isRevealed = isRevealed
        self.height = height
        self.labelWidth = labelWidth
        self.label = label()
        _progress = State(initialValue: isRevealed ? 1 : 0)
    }

    var body: some View {
        GeometryReader { geometry in
            let spacing: CGFloat = labelWidth > 0 ? 8 : 0
            let availableWidth = max(0, geometry.size.width - labelWidth - spacing)
            HStack(spacing: spacing) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(color)
                    .frame(width: availableWidth * fraction * progress, height: height)
                if labelWidth > 0 {
                    label.frame(width: labelWidth, alignment: .leading)
                }
            }
            .frame(height: geometry.size.height)
        }
        .frame(height: height)
        .task(id: isRevealed) {
            guard isRevealed else { return }
            defer { progress = 1 }
            guard progress < 1 else { return }

            await YearInReviewAnimation.animate(duration: 0.65) {
                progress = $0
            }
        }
    }
}
