//
//  YearInReviewAnimation.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

// helper to bypass swiftui animation with a custom animation curve
// there are various issues with regular animations messing with e.g. position changes happening at the same time

enum YearInReviewAnimation {
    @MainActor
    static func animate(duration: TimeInterval, update: (Double) -> Void) async {
        let elapsedTime: () -> TimeInterval
        if #available(iOS 16, *) {
            let clock = ContinuousClock()
            let start = clock.now
            elapsedTime = {
                start.duration(to: clock.now) / .seconds(1)
            }
        } else {
            let start = Date()
            elapsedTime = {
                Date().timeIntervalSince(start)
            }
        }

        while !Task.isCancelled {
            let elapsed = min(elapsedTime() / duration, 1)

            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                update(1 - pow(1 - elapsed, 3))
            }

            guard elapsed < 1 else { return }
            do {
                try await Task.sleep(nanoseconds: 16_666_667) // 60fps
            } catch {
                return
            }
        }
    }
}
