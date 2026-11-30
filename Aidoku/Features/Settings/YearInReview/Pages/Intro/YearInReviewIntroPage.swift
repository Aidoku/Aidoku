//
//  YearInReviewIntroPage.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

struct YearInReviewIntroPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Image(systemName: "gift.fill")
                .font(.system(size: 64, weight: .bold))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(NSLocalizedString("AIDOKU_YEAR_IN_REVIEW"))
                    .font(.largeTitle.bold())
                Text(String(YearInReviewConfiguration.year))
                    .font(.system(size: 88, weight: .bold, design: .rounded))
                    .foregroundStyle(.tint)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
            Text(NSLocalizedString("YEAR_IN_REVIEW_INTRO"))
                .font(.title3)
            Text(NSLocalizedString("YEAR_IN_REVIEW_DATE_RANGE"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
