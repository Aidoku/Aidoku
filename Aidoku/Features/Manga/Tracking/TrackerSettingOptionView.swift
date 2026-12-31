//
//  TrackerSettingOptionView.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 6/26/22.
//

import SwiftUI

enum TrackerSettingOptionType {
    case menu
    case counter
    case date
}

enum NumberType {
    case int
    case float
}

struct TrackerSettingOptionView: View {

    var title: String
    var type: TrackerSettingOptionType

    let options: [String]
    @Binding var selectedOption: Int?
    @Binding var count: Float?
    @Binding var total: Float?
    @Binding var date: Date?

    var numberType: NumberType = .int

    private let dateFormatter: DateFormatter
#if os(macOS)
    @State private var showCounterPopover = false
    private let maxCount: Float
#else
    private let coordinator: TrackerSettingOptionViewCoordinator
#endif

    @Environment(\.colorScheme) private var colorScheme

    private var backgroundColor: Color {
        switch colorScheme {
            case .light:
                return Color(.secondarySystemBackground)
            case .dark:
                return Color(.tertiarySystemBackground)
            @unknown default:
                return Color(.secondarySystemBackground)
        }
    }

    init(
        _ title: String,
        type: TrackerSettingOptionType = .counter,
        options: [String] = [],
        selectedOption: Binding<Int?> = Binding.constant(nil),
        count: Binding<Float?> = Binding.constant(nil),
        total: Binding<Float?> = Binding.constant(nil),
        date: Binding<Date?> = Binding.constant(nil),
        numberType: NumberType = .int
    ) {
        self.title = title
        self.type = type
        self.options = options
        self._selectedOption = selectedOption
        self._count = count
        self._total = total
        self._date = date
        self.numberType = numberType

        dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .short
        dateFormatter.timeStyle = .none

#if os(macOS)
        maxCount = total.wrappedValue == 0 || total.wrappedValue == nil ? 2000 : total.wrappedValue!
#else
        coordinator = TrackerSettingOptionViewCoordinator(
            // FIXME: probably not gonna need more than 2k chapters, right?
            total: Int(total.wrappedValue == 0 || total.wrappedValue == nil ? 2000 : total.wrappedValue!),
            numberType: numberType
        )
#endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .foregroundColor(Color(.secondaryLabel))
                .font(.system(size: 14))
            HStack {
                if type == .counter {
                    Button {
#if os(macOS)
                        showCounterPopover = true
#else
                        showPicker()
#endif
                    } label: {
                        Text(
                            // swiftlint:disable:next empty_count
                            "\(count == nil || count == 0 ? "-" : String(format: numberType == .int ? "%.0f" : "%.1f", count!))" +
                            " / " +
                            "\(total == nil || total == 0 ? "-" : String(format: numberType == .int ? "%.0f" : "%.1f", total!))"
                        )
                            .font(.system(size: 14))
                            .foregroundColor(Color(.label))
                    }
#if os(macOS)
                    .buttonStyle(.plain)
                    .popover(isPresented: $showCounterPopover) { counterEditor }
#endif
                }
                if type == .date {
                    ZStack {
                        DatePicker("", selection: Binding<Date>(get: { date ?? Date() }, set: {
                            if $0 > Date() {
                                date = nil
                            } else {
                                date = $0
                            }
                        }), displayedComponents: [.date])
                            .datePickerStyle(CompactDatePickerStyle())
                            .labelsHidden()
                        HStack {
                            Image(systemName: "calendar")
                                .foregroundColor(.secondary)
                                .scaleEffect(0.85)
                                .padding([.leading], -2)
                                .padding([.trailing], -4)
                            Spacer()
                            if let date = date {
                                Text(date, formatter: dateFormatter)
                                    .font(.system(size: 14))
                                    .lineLimit(1)
                                Spacer()
                            }
                        }
                        .padding([.leading, .trailing], 8)
                        .frame(width: 104, height: 38)
                        .background(backgroundColor)
                        .userInteractionDisabled() // hack for custom DatePicker label
                    }
                }
                if type == .menu && !options.isEmpty {
                    Menu {
                        ForEach(0..<options.count, id: \.self) { i in
                            Button {
                                selectedOption = i
                            } label: {
                                if selectedOption == i {
                                    Label(options[i], systemImage: "checkmark")
                                } else {
                                    Text(options[i])
                                }
                            }
                        }
                    } label: {
                        Text(options[selectedOption ?? 0])
                            .font(.system(size: 14))
                            .lineLimit(1)
                            .foregroundColor(Color(.label))
                            .minimumScaleFactor(0.5)
                        Spacer()
                        Image(systemName: "chevron.down")
                            .scaleEffect(0.8)
                            .foregroundColor(Color(.label))
                    }
                }
            }
            .padding([.leading, .trailing], 8)
            .frame(width: 104, height: 38)
            .background(backgroundColor)
            .cornerRadius(8)
        }
    }

#if os(macOS)
    /// macOS replacement for the iOS UIPickerView alert: a stepper + number field.
    private var counterEditor: some View {
        let step: Float = numberType == .int ? 1 : 0.1
        let value = Binding<Float>(
            get: { count ?? 0 },
            set: { count = min(max(0, $0), maxCount) }
        )
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            HStack {
                TextField(title, value: value, format: .number.precision(.fractionLength(numberType == .int ? 0 : 1)))
                    .frame(width: 80)
                Stepper(title, value: value, in: 0...maxCount, step: step)
                    .labelsHidden()
                if let total, total > 0 {
                    Text("/ " + String(format: numberType == .int ? "%.0f" : "%.1f", total))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
    }
#else
    func showPicker() {
        coordinator.pickerView.selectRow(numberType == .int ? Int(count ?? 0) : Int((count ?? 0) * 10), inComponent: 0, animated: false)

        let alert = UIAlertController(title: title, message: "\n\n\n\n\n\n\n\n", preferredStyle: .alert)

        alert.view.addSubview(coordinator.pickerView)
        coordinator.pickerView.translatesAutoresizingMaskIntoConstraints = false
        coordinator.pickerView.centerXAnchor.constraint(equalTo: alert.view.centerXAnchor).isActive = true
        coordinator.pickerView.centerYAnchor.constraint(equalTo: alert.view.centerYAnchor, constant: -5).isActive = true
        coordinator.pickerView.widthAnchor.constraint(equalToConstant: 250).isActive = true
        coordinator.pickerView.heightAnchor.constraint(equalToConstant: 150).isActive = true

        alert.addAction(UIAlertAction(title: NSLocalizedString("OK"), style: .default) { _ in
            let pickerValue = coordinator.pickerView.selectedRow(inComponent: 0)
            count = numberType == .int ? Float(pickerValue) : Float(pickerValue) / 10
        })
        alert.addAction(UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel, handler: nil))
        UIApplication.shared.appDelegate?.visibleViewController?.present(alert, animated: true)
    }
#endif
}
