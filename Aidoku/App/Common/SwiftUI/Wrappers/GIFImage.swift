//
//  GIFImage.swift
//  Aidoku
//
//  Created by Skitty on 6/23/25.
//

import SwiftUI

#if os(macOS)
import AppKit

/// macOS: NSImageView animates GIF data natively (Gifu is UIKit-only).
struct GIFImage: NSViewRepresentable {
    var image: NSImage?
    var data: Data
    var contentMode: ContentMode = .fill

    func makeNSView(context: Context) -> NSImageView {
        let imageView = NSImageView(frame: .zero)
        imageView.animates = true
        imageView.imageAlignment = .alignCenter
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        return imageView
    }

    func updateNSView(_ nsView: NSImageView, context: Context) {
        nsView.image = NSImage(data: data) ?? image
        // NSImageView has no aspect-fill; fill is approximated by proportional scaling + clipping
        nsView.imageScaling = .scaleProportionallyUpOrDown
    }
}
#else
import Gifu

struct GIFImage: UIViewRepresentable {
    var image: UIImage?
    var data: Data
    var contentMode: ContentMode = .fill

    func makeUIView(context: Context) -> GIFImageView {
        let imageView = GIFImageView(frame: .zero)
        imageView.isUserInteractionEnabled = true
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return imageView
    }

    func updateUIView(_ uiView: GIFImageView, context: Context) {
        uiView.image = image
        uiView.animate(withGIFData: data)
        uiView.contentMode = switch contentMode {
            case .fit: .scaleAspectFit
            case .fill: .scaleAspectFill
        }
    }
}
#endif
