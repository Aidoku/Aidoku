//
//  YearInReviewHeader.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

struct YearInReviewHeader: View {
    static let height: CGFloat = 44

    let usesLightText: Bool

    var body: some View {
        HStack(spacing: 5) {
            Text(NSLocalizedString("AIDOKU"))
            Text(String(format: NSLocalizedString("YEAR_IN_REVIEW_%@"), String(YearInReviewConfiguration.year)))
                .opacity(0.5)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(usesLightText ? Color.white : Color.primary)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.leading, 24)
        .padding(.trailing, 80)
        .frame(height: Self.height)
        .allowsHitTesting(false)
    }
}
