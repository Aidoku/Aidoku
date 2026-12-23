//
//  ListButtonStyle.swift
//  Aidoku
//
//  Created by Skitty on 2/1/25.
//

import SwiftUI

struct ListButtonStyle: ButtonStyle {
    var tint: Bool = true

    @ContentBuilder
    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .padding(.vertical, 12)
            .padding(.horizontal)
            .frame(maxWidth: .infinity, alignment: .leading)
#if os(visionOS)
            .background(configuration.isPressed ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear))
            .contentShape(.hoverEffect, Rectangle())
#else
            .background(
                Group {
                    if configuration.isPressed {
                        Color(UIColor.systemGray4)
                            .animation(nil, value: configuration.isPressed)
                    } else {
                        Color(UIColor.systemBackground)
                            .animation(.easeInOut(duration: 0.2), value: configuration.isPressed)
                    }
                }
            )
#endif
            .contentShape(Rectangle())
        if tint {
            label.foregroundStyle(.tint)
        } else {
            label
        }
    }
}
