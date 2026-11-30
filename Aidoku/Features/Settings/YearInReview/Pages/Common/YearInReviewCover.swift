//
//  YearInReviewCover.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import SwiftUI

struct YearInReviewCover: View {
    let series: YearInReviewSummary.Series
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        MangaCoverView(
            coverImage: series.coverUrl?.absoluteString ?? "",
            width: width,
            height: height,
            animation: nil
        )
    }
}
