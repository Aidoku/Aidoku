//
//  MacCarousel.swift
//  Aidoku (macOS)
//
//  SwiftUI replacement for the UICollectionView-based `Carousel` (Features/Source/Home),
//  same name and initializer. Items are container-width pages (or `itemWidth` wide) in a
//  paging horizontal scroll that wraps around on auto-scroll, and can be paused.
//

#if os(macOS)
import SwiftUI

struct Carousel<Data: RandomAccessCollection, Content: View>: View {
    let data: Data
    let content: (Int, Data.Element) -> Content
    let autoScrollInterval: TimeInterval?
    let itemWidth: CGFloat?
    let itemHeight: CGFloat?
    @Binding var currentPage: Int
    @Binding var autoScrollPaused: Bool

    @State private var scrollID: Int?
    @State private var isHovering = false

    init(
        _ data: Data,
        autoScrollInterval: TimeInterval? = nil,
        itemWidth: CGFloat? = nil,
        itemHeight: CGFloat? = nil,
        currentPage: Binding<Int> = .constant(0),
        autoScrollPaused: Binding<Bool> = .constant(false),
        content: @escaping (Int, Data.Element) -> Content
    ) {
        self.data = data
        self.content = content
        self.autoScrollInterval = autoScrollInterval
        self.itemWidth = itemWidth
        self.itemHeight = itemHeight
        self._currentPage = currentPage
        self._autoScrollPaused = autoScrollPaused
    }

    private var elements: [Data.Element] { Array(data) }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(elements.indices, id: \.self) { index in
                    content(index, elements[index])
                        .frame(height: itemHeight)
                        .if(itemWidth == nil) { $0.containerRelativeFrame(.horizontal) }
                        .if(itemWidth != nil) { $0.frame(width: itemWidth) }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.never)
        .scrollDisabled(elements.count <= 1)
        .scrollPosition(id: $scrollID)
        .frame(height: itemHeight)
        .overlay(alignment: .bottom) { pageControl }
        // pause while the pointer is over the carousel, like a hover-to-read banner
        .onHover { isHovering = $0 }
        .onChange(of: scrollID) { _, id in
            if let id { currentPage = id }
        }
        .task(id: autoScrollTaskID) {
            guard let autoScrollInterval, elements.count > 1, !autoScrollPaused, !isHovering else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(autoScrollInterval))
                guard !Task.isCancelled else { return }
                let next = ((scrollID ?? 0) + 1) % elements.count
                withAnimation(.easeInOut(duration: 0.4)) { scrollID = next }
            }
        }
    }

    private var autoScrollTaskID: String {
        "\(elements.count)-\(autoScrollPaused)-\(isHovering)"
    }

    @ViewBuilder
    private var pageControl: some View {
        if elements.count > 1 {
            HStack(spacing: 6) {
                ForEach(elements.indices, id: \.self) { index in
                    Circle()
                        .fill(index == (scrollID ?? 0) ? Color.primary : Color.secondary.opacity(0.4))
                        .frame(width: 6, height: 6)
                        .onTapGesture {
                            withAnimation { scrollID = index }
                        }
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .background(.regularMaterial, in: .capsule)
            .padding(.bottom, 6)
            .opacity(isHovering ? 1 : 0.6)
        }
    }
}
#endif
