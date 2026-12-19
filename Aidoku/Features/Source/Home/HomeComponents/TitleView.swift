//
//  TitleView.swift
//  Aidoku
//
//  Created by Skitty on 12/30/24.
//

import SwiftUI

struct TitleView: View {
    let title: String
    var subtitle: String?
    var onTitleClick: (() -> Void)?

    @ObservedObject private var themeObserver = ThemeObserver.shared

    private var sectionStyle: SourceSectionStyle {
        themeObserver.theme.sourceStyle?.sectionStyle ?? .standard
    }

    private var accent: Color { Color(uiColor: themeObserver.theme.accent) }

    var body: some View {
        if let onTitleClick {
            Button {
                onTitleClick()
            } label: {
                HStack(spacing: 8) {
                    titleView
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .padding(.horizontal)
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 8) {
                titleView
                Spacer(minLength: 0)
            }
            .padding(.horizontal)
        }
    }

    @ViewBuilder
    private var titleView: some View {
        HStack(alignment: .center, spacing: 8) {
            if sectionStyle == .rule {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(accent)
                    .frame(width: 3, height: 17)
            }
            VStack(alignment: .leading, spacing: 1) {
                styledTitle
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private var styledTitle: some View {
        switch sectionStyle {
            case .rule:
                Text(title.uppercased())
                    .font(.subheadline.weight(.bold))
                    .kerning(1.1)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            case .pill:
                Text(title)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(accent.opacity(0.16))
                    )
            case .underline:
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                    RoundedRectangle(cornerRadius: 1.25)
                        .fill(accent)
                        .frame(width: 28, height: 2.5)
                }
            case .standard:
                Text(title)
                    .font(.title3)
                    .fontWeight(.semibold)
        }
    }
}
