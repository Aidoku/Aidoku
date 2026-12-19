//
//  SourceSiteHeader.swift
//  Aidoku
//
//  The masthead at the top of a source's page, drawn the way that source's
//  website draws its own.
//

import AidokuRunner
import SwiftUI

struct SourceSiteHeader: View {
    let source: AidokuRunner.Source

    @ObservedObject private var themeObserver = ThemeObserver.shared

    private var theme: AidokuTheme { themeObserver.theme }

    private var accent: Color { Color(uiColor: theme.accent) }

    var body: some View {
        if let style = theme.sourceStyle, !style.wordmark.isEmpty {
            content(for: style)
        }
    }

    @ViewBuilder
    private func content(for style: SourceStyle) -> some View {
        switch style.headerStyle {
            case .masthead:
                VStack(alignment: .leading, spacing: 6) {
                    wordmark(style, color: accent, size: 27)
                    if let tagline = style.tagline {
                        Text(tagline)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    RoundedRectangle(cornerRadius: 2)
                        .fill(accent)
                        .frame(height: 3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 6)
            case .bar, .gradient:
                ZStack(alignment: .bottomLeading) {
                    band(for: style)
                    VStack(alignment: .leading, spacing: 3) {
                        wordmark(style, color: .white, size: 24)
                        if let tagline = style.tagline {
                            Text(tagline)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.82))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: style.tagline == nil ? 62 : 80)
        }
    }

    @ViewBuilder
    private func band(for style: SourceStyle) -> some View {
        if style.headerStyle == .gradient {
            ZStack {
                Color.black
                LinearGradient(
                    colors: [accent, accent.opacity(0.7)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        } else {
            accent
        }
    }

    private func wordmark(_ style: SourceStyle, color: Color, size: CGFloat) -> some View {
        Text(style.wordmark)
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .kerning(0.6)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}
