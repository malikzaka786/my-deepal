import DeepalKit
import SwiftUI

/// Capacities and prices. Pushed from Energy and from Settings.
struct EnergyCosts: View {
    let energy: EnergyModel
    @Environment(\.dismiss) private var dismiss
    @State private var capacity: String
    @State private var price: String
    @State private var currency: String
    @State private var tank: String
    @State private var petrol: String

    init(energy: EnergyModel) {
        self.energy = energy
        let rate = energy.log.rate
        let style = Decimal.FormatStyle.number.grouping(.never).precision(.fractionLength(0...16))
        _capacity = State(initialValue: rate.map { $0.capacity.formatted(.number.grouping(.never).precision(.fractionLength(0...12))) } ?? "")
        _price = State(initialValue: rate?.price?.formatted(style) ?? "")
        _currency = State(initialValue: rate?.currency ?? Locale.current.currency?.identifier ?? "PKR")
        _tank = State(initialValue: rate?.tankCapacity?.formatted(.number.grouping(.never).precision(.fractionLength(0...12))) ?? "")
        _petrol = State(initialValue: rate?.fuelPrice?.formatted(style) ?? "")
    }

    private var rate: ElectricityRate? {
        guard let kWh = ElectricityRate.parse(capacity) else { return nil }
        let amount = ElectricityRate.parse(price)
        let litres = ElectricityRate.parse(tank)
        let fuelAmount = ElectricityRate.parse(petrol)
        guard price.isEmpty || amount != nil, tank.isEmpty || litres != nil,
              petrol.isEmpty || fuelAmount != nil else { return nil }
        return ElectricityRate(capacity: NSDecimalNumber(decimal: kWh).doubleValue, price: amount, currency: currency,
                               tankCapacity: litres.map { NSDecimalNumber(decimal: $0).doubleValue }, fuelPrice: fuelAmount)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading("Vehicle")
                field("Usable battery", "battery.100percent", $capacity, prompt: "Set capacity", unit: "kWh", focus: .capacity)
                field("Fuel tank", "fuelpump.fill", $tank, prompt: "Set capacity", unit: "L", focus: .tank)
                heading("Rates").padding(.top, 26)
                NavigationLink { CurrencyList(currency: $currency) } label: {
                    InfoRow(symbol: "banknote", title: "Currency", titleColor: .primary, chevron: true) { Text(currency).fontWeight(.medium) }
                }
                .buttonStyle(.plain)
                field("Electricity", "bolt", $price, prompt: "Set price / kWh", unit: "/ kWh", focus: .price)
                field("Petrol", "fuelpump.fill", $petrol, prompt: "Set price / L", unit: "/ L", focus: .petrol)
                VStack(alignment: .leading, spacing: 14) {
                    if rate == nil, !capacity.isEmpty || !price.isEmpty || !tank.isEmpty || !petrol.isEmpty {
                        Label(capacity.isEmpty ? "Add the usable battery capacity to save."
                              : "Enter capacities above zero and prices of zero or more. Use numbers without thousands separators.",
                              systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(Theme.warn)
                    }
                    if let message = energy.storageError { Text(message).foregroundStyle(Theme.warn) }
                    Label("Leave a price blank to track usage only. Enter 0 for free electricity.", systemImage: "info.circle")
                        .font(.callout.weight(.medium)).foregroundStyle(Color.accentColor)
                        .icePanel()
                    if let full = rate?.cost(points: 100) {
                        Text("A full battery costs about \(full.formatted(.currency(code: currency))).")
                            .font(.callout).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                    Text("Changing rates updates past estimates.").font(.callout).foregroundStyle(Theme.muted)
                }
                .padding(.vertical, 20)
                HairlineDivider()
                NavigationLink { EstimatesHelp() } label: {
                    HStack {
                        Text("How estimates work").font(.callout.weight(.medium))
                        Spacer()
                        Chevron()
                    }
                    .frame(minHeight: 56).contentShape(Rectangle())
                    .overlay(alignment: .bottom) { HairlineDivider() }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18).padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground().ignoresSafeArea())
        .pageHeader("Energy costs") {
            Button("Save") {
                if let rate {
                    energy.setRate(rate)
                    if energy.storageError == nil { dismiss() }
                }
            }
            .disabled(rate == nil)
        }
    }

    private enum Field: Hashable { case capacity, tank, price, petrol }
    @FocusState private var focused: Field?

    private func heading(_ text: String) -> some View {
        Text(text).font(.title2.bold()).padding(.top, 10).accessibilityAddTraits(.isHeader)
    }

    private func field(_ title: String, _ symbol: String, _ value: Binding<String>, prompt: String, unit: String, focus: Field) -> some View {
        InfoRow(symbol: symbol, title: title, titleColor: .primary, editable: true) {
            HStack(spacing: 5) {
                TextField(title, text: value, prompt: Text(prompt).foregroundStyle(Color.accentColor))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.decimalPad)
                    .focused($focused, equals: focus)
                    .frame(minWidth: 120, minHeight: 32)
                    .accessibilityLabel(title)
                    .accessibilityHint(prompt + ", " + unit)
                if !value.wrappedValue.isEmpty { Text(unit).fixedSize().foregroundStyle(Theme.muted).accessibilityHidden(true) }
            }
            .fontWeight(.medium)
        }
        .onTapGesture { focused = focus }
    }
}

private struct CurrencyList: View {
    @Binding var currency: String
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss
    private var codes: [String] {
        Locale.commonISOCurrencyCodes.filter { code in
            search.isEmpty || code.localizedCaseInsensitiveContains(search) || name(code).localizedCaseInsensitiveContains(search)
        }.sorted()
    }

    private func name(_ code: String) -> String { Locale.current.localizedString(forCurrencyCode: code) ?? code }

    var body: some View {
        List {
            Section {
                TextField("Name or code", text: $search, prompt: Text("Search by name or code"))
                    .autocorrectionDisabled()
            }
            .listRowBackground(Theme.surface)
            Section {
                if codes.isEmpty { Text("No currency found").foregroundStyle(Theme.muted) }
                ForEach(codes, id: \.self) { code in
                    Button {
                        currency = code
                        dismiss()
                    } label: {
                        HStack {
                            Text(code).font(.headline)
                            Text(name(code)).foregroundStyle(Theme.muted)
                            Spacer()
                            if code == currency { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(code == currency ? .isSelected : [])
                }
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground().ignoresSafeArea())
        .pageHeader("Currency")
    }
}
