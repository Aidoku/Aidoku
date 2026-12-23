//
//  SelectFilterView.swift
//  Aidoku
//
//  Created by Skitty on 3/14/24.
//

import AidokuRunner
import SwiftUI

struct SelectFilterView: View {
    let filter: AidokuRunner.Filter

    @Binding var enabledFilters: [FilterValue]

    private let selectFilter: AidokuRunner.SelectFilter

    @State private var showingSheet = false
    @State private var selectedOption: String

    init(filter: AidokuRunner.Filter, enabledFilters: Binding<[FilterValue]>) {
        self.filter = filter
        self._enabledFilters = enabledFilters

        guard case let .select(value) = filter.value else {
            fatalError("invalid filter type")
        }
        self.selectFilter = value

        let initialValue = if
            let enabledFilter = enabledFilters.wrappedValue.first(where: { $0.id == filter.id }),
            case let .select(_, value) = enabledFilter
        {
            value
        } else {
            value.resolvedDefaultValue
        }
        self._selectedOption = State(initialValue: initialValue)
    }

    var body: some View {
        Group {
            let label = FilterLabelView(
                name: filter.title ?? "",
                active: selectedOption != selectFilter.resolvedDefaultValue,
                chevron: true
            )
            Menu {
                ForEach(selectFilter.options.indices, id: \.self) { offset in
                    let option = selectFilter.options[offset]
                    let value = selectFilter.ids?[safe: offset] ?? option
                    Button {
                        selectedOption = value
                    } label: {
                        HStack {
                            Text(option)
                            Spacer()
                            if selectedOption == value {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                }
            } label: {
                label
            }
        }
        .sheet(isPresented: $showingSheet) {
            PlatformNavigationStack {
                ScrollView(.vertical) {
                    SelectFilterGroupView(
                        filter: filter,
                        selectedOption: $selectedOption
                    )
                }
                .navigationTitle(filter.title?.localizedCapitalized ?? "")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onChange(of: selectedOption) { _ in
            updateFilter()
        }
        .onChange(of: enabledFilters) { _ in
            if let enabledFilter = enabledFilters.first(where: { $0.id == filter.id }) {
                if case let .select(_, value) = enabledFilter {
                    selectedOption = value
                }
            } else {
                selectedOption = selectFilter.resolvedDefaultValue
            }
        }
    }

    func updateFilter() {
        let value = selectedOption
        let isDefault = value == selectFilter.resolvedDefaultValue
        let filterValue = FilterValue.select(id: filter.id, value: value)

        if let index = enabledFilters.firstIndex(where: { $0.id == filter.id }) {
            if isDefault {
                enabledFilters.remove(at: index)
            } else {
                enabledFilters[index] = filterValue
            }
        } else if !isDefault {
            enabledFilters.append(filterValue)
        }
    }
}

struct SelectFilterGroupView: View {
    let filter: AidokuRunner.Filter
    var searchText: String?

    @Binding var selectedOption: String

    struct Option: Identifiable {
        var id = UUID()
        let title: String
        let value: String
    }

    private let selectFilter: AidokuRunner.SelectFilter
    private let allOptions: [Option]

    @State private var filteredOptions: [Option]

    init(filter: AidokuRunner.Filter, searchText: String? = nil, selectedOption: Binding<String>) {
        self.filter = filter
        self.searchText = searchText
        self._selectedOption = selectedOption

        guard case let .select(value) = filter.value else {
            fatalError("invalid filter type")
        }
        self.selectFilter = value
        self.allOptions = value.options.enumerated().map { offset, option in
            let id = value.ids?[safe: offset] ?? option
            return Option(title: option, value: id)
        }
        if let searchText, !searchText.isEmpty {
            self._filteredOptions = State(initialValue: allOptions.filter { $0.title.localizedCaseInsensitiveContains(searchText) })
        } else {
            self._filteredOptions = State(initialValue: allOptions)
        }
    }

    var body: some View {
        Group {
            if selectFilter.usesTagStyle {
                tagBody
            } else {
                listBody
            }
        }
        .onChange(of: searchText) { newValue in
            if let newValue, !newValue.isEmpty {
                filteredOptions = allOptions.filter { $0.title.localizedCaseInsensitiveContains(newValue) }
            } else {
                filteredOptions = allOptions
            }
        }
    }

    var tagBody: some View {
        WrappingHStack(filteredOptions, id: \.id) { option in
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedOption = option.value
                }
            } label: {
                Text(option.title)
            }
            .buttonStyle(SelectButtonStyle(selected: selectedOption == option.value))
            .padding([.trailing, .bottom], 8)
        }
        .padding(.horizontal)
        .padding(.top, 2)
    }

    var listBody: some View {
        VStack(spacing: 0) {
            ForEach(filteredOptions) { option in
                Button {
                    selectedOption = option.value
                } label: {
                    HStack {
                        ZStack {
                            let selected = selectedOption == option.value
                            RoundedRectangle(cornerRadius: 5)
                                .fill(selected ? Color.accentColor : Color(uiColor: .secondarySystemFill))
                                .aspectRatio(1, contentMode: .fill)
                                .frame(width: 24)
                            if selected {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.white)
                                    .font(.system(size: 14).weight(.semibold))
                            }
                        }
                        Text(option.title)
                            .padding(.leading, 1)
                            .lineLimit(1)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .padding(.vertical, 8)
                    .padding(.horizontal)
                }
                .buttonStyle(SelectHighlightButtonStyle())
            }
        }
    }
}

private struct SelectButtonStyle: ButtonStyle {
    var selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let foregroundColor = selected ? Color.white : Color.primary
        let backgroundColor = selected ? Color.accentColor : Color(uiColor: .secondarySystemBackground)
        return // HStack(spacing: 5) {
            configuration.label
                .font(.callout)
//            if selected {
//                Image(systemName: "checkmark")
//                    .font(.callout.weight(.medium))
//            }
//        }
        .padding(.vertical, 5)
        .padding(.horizontal, 12)
        .foregroundStyle(foregroundColor.opacity(configuration.isPressed ? 0.7 : 1))
#if os(visionOS)
        .glassFill(highlighted: selected, in: RoundedRectangle(cornerRadius: 8))
#else
        .background(backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 8))
#endif
    }
}
