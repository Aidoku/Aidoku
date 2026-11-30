//
//  YearInReviewCoverBackground.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import NukeUI
import SwiftUI

struct YearInReviewCoverBackground: View {
    let coverUrl: URL
    let isActive: Bool

    @State private var isShifting = false

    var body: some View {
        GeometryReader { geometry in
            LazyImage(url: coverUrl) { state in
                if let image = state.image {
                    ZStack {
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .scaleEffect(1.4)
                            .offset(x: isShifting ? 50 : -50, y: isShifting ? -40 : 40)
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .rotationEffect(.degrees(isShifting ? 160 : 200))
                            .scaleEffect(1.6)
                            .opacity(0.6)
                            .blendMode(.screen)
                    }
                    .compositingGroup()
                    .saturation(1.3)
                    .blur(radius: 70, opaque: true)
                    .overlay {
                        LinearGradient(
                            colors: [.black.opacity(0.35), .black.opacity(0.65)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .background(Color.black)
        .allowsHitTesting(false)
        .task(id: isActive) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isShifting = false
            }
            guard isActive else { return }
            withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) {
                isShifting = true
            }
        }
    }
}
