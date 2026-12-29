import DeepalKit
import SwiftUI

struct ControlsView: View {
    @Bindable var model: CarModel
    @Bindable var nav: AppNavigation
    @State private var confirmation: Confirmation?

    private var pages: [AppNavigation.ControlsPage] {
        guard let s = model.state, s.hasReading else { return [.vehicle] }
        let climate = s.supports(.climate) || s.climateTimer?.status == "scheduled"
        let seats = s.supports(.steeringHeat) || Seat.allCases.contains { s.supports($0, .heat) || s.supports($0, .vent) }
        return [.vehicle] + (climate ? [.climate] : []) + (seats ? [.seats] : [])
    }
    private var page: AppNavigation.ControlsPage { pages.contains(nav.controls) ? nav.controls : .vehicle }

    var body: some View {
        RootScreen(model: model, nav: nav, name: "Controls", subpage: page.rawValue) { await model.load() } title: { ScreenTitle("Controls") } pinned: {
            SubTabs(options: pages, selection: Binding(get: { page }, set: { nav.controls = $0 })) { $0.rawValue }
        } content: {
            ServiceGate(model: model, nav: nav) { state in
                switch page {
                case .vehicle: VehicleControls(model: model, state: state, confirm: confirm)
                case .climate: ClimatePanel(model: model, state: state)
                case .seats: SeatsPanel(model: model, nav: nav, state: state)
                }
            }
            .padding(.top, 10)
        }
        .confirmationDialog(
            confirmation?.title ?? "",
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible,
            presenting: confirmation
        ) { c in
            Button(c.actionTitle) { Task { await model.run(c.command, key: c.key) } }
        } message: { c in
            Text(c.message)
        }
    }

    private func confirm(_ choice: Confirmation) {
        if model.usesSecureControls, let action = choice.command.protectedAction {
            model.askControl(action)
        } else { confirmation = choice }
    }
}

/// Two facts side by side under the subtabs, stacked when they do not fit.
struct StatusPair<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                leading.fixedSize().frame(maxWidth: .infinity)
                VerticalRule()
                trailing.fixedSize().frame(maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 4) { leading; trailing }
        }
        .frame(minHeight: 44)
    }
}
