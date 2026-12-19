//
//  ListingsHeaderView.swift
//  Aidoku
//
//  Created by Skitty on 2/14/24.
//

import SwiftUI
import AidokuRunner

struct ListingsHeaderView: View {
    let source: AidokuRunner.Source
    @Binding var listings: [AidokuRunner.Listing]
    @Binding var selectedListing: Int

    @State private var error: Error?
    @State private var listingsLoaded: Bool = false

    @ObservedObject private var themeObserver = ThemeObserver.shared

    /// Chips take the shape the open site uses for its own navigation.
    private var chipRadius: CGFloat {
        themeObserver.theme.sourceStyle?.chipRadius ?? 100
    }

    private func chipTitle(_ option: String) -> String {
        themeObserver.theme.sourceStyle?.sectionStyle == .rule ? option.uppercased() : option
    }

    var body: some View {
        Group {
            if let error {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.headline)
                        .foregroundStyle(.secondary)

                    Group {
                        let text = error.aidokuDescription()
                        Text(text)
                    }
                    .foregroundStyle(.secondary)
                }
            } else if !listings.isEmpty || listingsLoaded {
                headerScrollView
                    .transition(.opacity)
            } else {
                Self.placeholder
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .init("refresh-listings"))) { _ in
            listingsLoaded = false
            self.error = nil
            Task {
                await load()
            }
        }
        .task {
            if listings.isEmpty {
                await load()
            }
        }
    }

    func load() async {
        do {
            let newListings = try await source.getListings()
            withAnimation {
                listings = newListings
                listingsLoaded = true
            }
        } catch {
            withAnimation {
                self.error = error
            }
        }
    }

    var headerScrollView: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                let options = if source.features.providesHome {
                    [NSLocalizedString("HOME")] + listings.map { $0.name }
                } else {
                    listings.map { $0.name }
                }
                ForEach(options.indices, id: \.self) { offset in
                    let option = options[offset]
                    let active = selectedListing == offset
                    Button {
                        selectedListing = offset
                    } label: {
                        Text(chipTitle(option))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(active ? Color.white : Color.primary)
                            .background(
                                RoundedRectangle(cornerRadius: chipRadius, style: .continuous)
                                    .fill(
                                        active
                                            ? Color(uiColor: .tintColor)
                                            : Color(uiColor: .secondarySystemFill)
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: chipRadius, style: .continuous)
                                    .stroke(
                                        active ? Color.clear : Color(uiColor: .tertiarySystemFill),
                                        lineWidth: 1
                                    )
                            )
                    }
                }
            }
            .padding(.horizontal)
        }
        .scrollClipDisabledPlease()
        .padding(.top, -11)
    }

    static var placeholder: some View {
        // skeleton loading
        HStack(spacing: 6) {
            ForEach(0..<3) { _ in
                Text("Loading")
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .font(.footnote.weight(.medium))
                    .background(
                        RoundedRectangle(cornerRadius: 100)
                            .foregroundColor(.init(uiColor: .secondarySystemFill))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 100)
                            .stroke(
                                Color(uiColor: .tertiarySystemFill),
                                style: .init(lineWidth: 1)
                            )
                    }
                    .redacted(reason: .placeholder)
                    .shimmering()
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
        .padding(.top, -11)
        .transition(.opacity)
    }
}

@available(iOS 17.0, macOS 14.0, *)
#Preview {
    @Previewable @State var selectedListing = 0
    @Previewable @State var listings: [AidokuRunner.Listing] = [
        .init(id: "1", name: "Listing 1"),
        .init(id: "2", name: "Listing 2")
    ]
    ListingsHeaderView(
        source: .demo(),
        listings: $listings,
        selectedListing: $selectedListing
    )
    .padding()
}
