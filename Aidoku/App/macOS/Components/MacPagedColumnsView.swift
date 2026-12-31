//
//  MacPagedColumnsView.swift
//  Aidoku (macOS)
//
//  SwiftUI replacement for CollectionView.mangaListLayout (UICollectionView compositional
//  layout) used by home list components: items flow into columns of `itemsPerPage` rows that
//  scroll horizontally with paging. Same metrics as iOS: 100pt rows, 10pt spacing, one column
//  per ~340pt of width, each column 90% of its share so the next one peeks in.
//

#if os(macOS)
import SwiftUI

struct MacPagedColumnsView: View {
    let items: [AnyView]
    let itemsPerPage: Int

    private static let itemHeight: CGFloat = 100
    private static let spacing: CGFloat = 10

    @State private var containerWidth: CGFloat = 0

    private var rows: Int { max(1, min(itemsPerPage, items.count)) }
    private var height: CGFloat { CGFloat(rows) * Self.itemHeight + CGFloat(rows - 1) * Self.spacing }
    private var columnWidth: CGFloat {
        let columnsToFit = max(1, floor(containerWidth / 340))
        return max(1, containerWidth * 0.9 / columnsToFit)
    }
    private var columns: [Range<Int>] {
        stride(from: 0, to: items.count, by: rows).map { $0..<min($0 + rows, items.count) }
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Self.spacing) {
                ForEach(columns, id: \.lowerBound) { range in
                    VStack(spacing: Self.spacing) {
                        ForEach(range, id: \.self) { index in
                            items[index]
                                .frame(height: Self.itemHeight)
                        }
                    }
                    .frame(width: columnWidth, alignment: .top)
                }
            }
            .scrollTargetLayout()
            .padding(.trailing, 40)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.never)
        .scrollDisabled(items.count <= rows)
        .frame(height: height)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
    }
}
#endif
