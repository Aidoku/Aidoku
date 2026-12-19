//
//  MangaGridItem.swift
//  Aidoku
//
//  Created by Skitty on 8/16/23.
//

import AidokuRunner
import SwiftUI
import NukeUI

struct MangaGridItem: View {
    var source: AidokuRunner.Source?
    let title: String
    let coverImage: String
    var bookmarked: Bool = false
    @ObservedObject var themeObserver: ThemeObserver = .shared

    static let gradient = Gradient(
        colors: (0...24).map { offset -> Color in
            let ratio = CGFloat(offset) / 24
            return Color.black.opacity(0.7 * pow(ratio, CGFloat(3)))
        }
    )

    /// Follows the appearance settings, and the source's own shape while browsing it.
    private var coverRadius: CGFloat {
        themeObserver.theme.coverRadius
    }

    private var borderWidth: CGFloat {
        themeObserver.theme.showsCoverBorder ? 1 : 0
    }

    /// Floating covers for sites that lay them out that way.
    private var shadowRadius: CGFloat {
        themeObserver.theme.sourceStyle?.cards == .elevated ? 7 : 0
    }

    var body: some View {
        let view = Rectangle()
            .fill(Color.clear)
            .aspectRatio(2/3, contentMode: .fill)
            .background {
                SourceImageView(
                    source: source,
                    imageUrl: coverImage,
                    downsampleWidth: 400 // reduces stuttering caused by rendering large images
                )
            }
            .overlay(
                LinearGradient(
                    gradient: Self.gradient,
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                bookmarkView,
                alignment: .topTrailing
            )
            .contentShape(RoundedRectangle(cornerRadius: coverRadius))
            .clipShape(RoundedRectangle(cornerRadius: coverRadius))
            .overlay(
                RoundedRectangle(cornerRadius: coverRadius)
                    .strokeBorder(Color(UIColor.quaternarySystemFill), lineWidth: borderWidth)
            )
            .overlay(
                Text(title)
                    .foregroundStyle(.white)
                    .font(.system(size: 15, weight: .medium))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .padding(8),
                alignment: .bottomLeading
            )
            .shadow(
                color: .black.opacity(shadowRadius > 0 ? 0.18 : 0),
                radius: shadowRadius,
                x: 0,
                y: shadowRadius > 0 ? 3 : 0
            )
        if coverImage.hasSuffix("gif") {
            // if the image is a gif, we can't use drawingGroup (static image)
            view
        } else {
            view.drawingGroup()
        }
    }

    @ContentBuilder
    var bookmarkView: some View {
        if bookmarked {
            Image("bookmark")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.tint)
                .frame(width: 17, height: 27, alignment: .topTrailing)
                .padding(.trailing, 8)
        } else {
            EmptyView()
        }
    }

    static var placeholder: some View {
        Rectangle()
            .fill(Color(uiColor: .secondarySystemFill))
            .aspectRatio(2/3, contentMode: .fill)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color(UIColor.quaternarySystemFill), lineWidth: 1)
            )
    }
}
