//
//  MangaCoverView.swift
//  Aidoku
//
//  Created by Skitty on 9/8/23.
//

import AidokuRunner
import SwiftUI
import Nuke
import NukeUI

struct MangaCoverView: View {
    var source: AidokuRunner.Source?

    let coverImage: String
    var width: CGFloat?
    var height: CGFloat?
    var downsampleWidth: CGFloat?
    var contentMode: ContentMode = .fill
    var placeholder = "MangaPlaceholder"
    var bookmarked: Bool = false
    var animation: Animation? = .default
    @ObservedObject var themeObserver: ThemeObserver = .shared

    /// Follows the appearance settings, and the source's own shape while browsing it.
    private var coverRadius: CGFloat {
        themeObserver.theme.coverRadius
    }

    private var borderWidth: CGFloat {
        themeObserver.theme.showsCoverBorder ? 1 : 0
    }

    private var shadowRadius: CGFloat {
        themeObserver.theme.sourceStyle?.cards == .elevated ? 7 : 0
    }

    var body: some View {
        SourceImageView(
            source: source,
            imageUrl: coverImage,
            width: width,
            height: height,
            downsampleWidth: downsampleWidth,
            contentMode: contentMode,
            placeholder: placeholder,
            animation: animation
        )
        .overlay(
            bookmarkView,
            alignment: .topTrailing
        )
        .clipShape(RoundedRectangle(cornerRadius: coverRadius))
        .overlay(
            RoundedRectangle(cornerRadius: coverRadius)
                .strokeBorder(Color(UIColor.quaternarySystemFill), lineWidth: borderWidth)
        )
        .shadow(
            color: .black.opacity(shadowRadius > 0 ? 0.18 : 0),
            radius: shadowRadius,
            x: 0,
            y: shadowRadius > 0 ? 3 : 0
        )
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
}
