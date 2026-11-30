//
//  YearInReviewPageFooter.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

struct YearInReviewPageFooter: View {
    let isIntro: Bool
    let isActive: Bool
    let isRevealed: Bool
    let usesLightText: Bool

    var body: some View {
        VStack(spacing: 0) {
            if isIntro {
                Text(NSLocalizedString("SWIPE_TO_CONTINUE"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Chevron(isActive: isIntro && isActive)
                .foregroundStyle(usesLightText ? Color.white.opacity(0.8) : Color.secondary)
                .frame(width: 48, height: 48)
        }
        .frame(maxWidth: .infinity)
        .opacity(isRevealed ? 1 : 0)
        .offset(y: isRevealed ? 0 : 10)
        .animation(.easeOut(duration: 0.28), value: isRevealed)
    }

    private struct Chevron: View {
        let isActive: Bool

        @State private var isBouncing = false

        var body: some View {
            Image(systemName: "chevron.compact.down")
                .font(.title3.bold())
                .imageScale(.large)
                .offset(y: isBouncing ? 6 : 0)
                .task(id: isActive) {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        isBouncing = false
                    }
                    guard isActive else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    withAnimation(
                        Animation.spring(response: 1.25, dampingFraction: 0.75, blendDuration: 0)
                            .delay(0.45)
                            .repeatForever(autoreverses: true)
                    ) {
                        isBouncing = true
                    }
                }
        }
    }
}
