//
//  YearInReviewOpenCell.swift
//  Aidoku
//
//  Created by skitty on 11/28/26.
//

import SwiftUI

struct YearInReviewOpenCell: View {
    var onOpen: () -> Void
    var onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onOpen) {
                InnerContent()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HighlightButtonStyle())
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14).weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(6)
                    .background(Circle().fill(Color(uiColor: .tertiarySystemFill)))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.primary)
            .padding([.top, .trailing], 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    struct HighlightButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
#if os(visionOS)
                .background(configuration.isPressed ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear))
                .contentShape(.hoverEffect, Rectangle())
#else
                .background(configuration.isPressed ? Color(uiColor: .systemGray4) : Color.clear)
#endif
        }
    }

    struct InnerContent: View {
        var isEmpty = false

        var body: some View {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "gift.fill")
                    .font(.title)
                    .foregroundStyle(isEmpty ? .gray : .accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        isEmpty
                            ? NSLocalizedString("NO_YEAR_IN_REVIEW_DATA")
                            : String(format: NSLocalizedString("AIDOKU_YEAR_IN_REVIEW_%@"), String(YearInReviewConfiguration.year))
                    )
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                    Text(NSLocalizedString(isEmpty ? "NO_YEAR_IN_REVIEW_DATA_TEXT" : "YEAR_IN_REVIEW_TAGLINE"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
            }
        }
    }
}
