import DeepalKit
import SwiftUI

/// Oil change countdown and alerts from the car, plus nearby readings from the OBD dongle.
struct HealthView: View {
    @Bindable var model: CarModel
    @Bindable var nav: AppNavigation
    @AppStorage("alertsSeenAt") private var seenAt = 0
    @AppStorage(CarModel.oilDoneKey) private var oilDoneKm = 0.0

    /// The offline sample never touches Bluetooth.
    private var pages: [AppNavigation.HealthPage] { model.isSample ? [.overview, .alerts] : [.overview, .alerts, .diagnostics] }

    var body: some View {
        RootScreen(model: model, nav: nav, name: "Health", subpage: nav.health.rawValue) { await model.load() } title: { ScreenTitle("Health") } pinned: {
            SubTabs(options: pages, selection: $nav.health) { $0.rawValue }
        } content: {
            switch nav.health {
            case .overview: ServiceGate(model: model, nav: nav) { overview($0) }
            case .alerts: alerts
            case .diagnostics: DiagnosticsPage(model: model.diagnostics, rate: model.energy.log.rate)
            }
        }
    }

    private func overview(_ state: ServiceState) -> some View {
        let service = OilService(odometerKm: state.odometerKm, completedKm: oilDoneKm > 0 ? oilDoneKm : nil)
        return VStack(alignment: .leading, spacing: 18) {
            odometer(state)
            VStack(spacing: 18) {
                OilChangePanel(service: service)
                VStack(spacing: 0) {
                    InfoRow(symbol: "arrow.trianglehead.2.clockwise", title: "Service interval", tint: .accentColor, titleColor: .primary) {
                        Text("Every " + Format.groupedKm(OilService.interval)).foregroundStyle(Theme.muted)
                    }
                    InfoRow(symbol: "calendar", title: "Following service", tint: .accentColor, titleColor: .primary, divider: false) {
                        Text(service.map { Format.groupedKm($0.followingKm) } ?? "—").foregroundStyle(Theme.muted)
                    }
                }
                .fontWeight(.semibold)
                .padding(.horizontal, 14)
                .card(padding: 0)
                WarningsCard(state: state)
            }
            .padding(.horizontal, -6)
            RecentAlerts(model: model, nav: nav, grouped: true)
        }
        .padding(.top, 14)
    }

    private func odometer(_ state: ServiceState) -> some View {
        let figure = Figure(state.odometerKm.map { Format.tenths($0) + " km" } ?? "—", size: 36, unit: .title3)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Odometer, " + (state.odometerKm.map { Format.tenths($0) + " kilometers" } ?? "not reported"))
        return VStack(alignment: .leading, spacing: 0) {
            Text("Odometer").font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack {
                    figure
                    Spacer(minLength: 8)
                    RefreshStatus(model: model, state: state)
                }
                VStack(alignment: .leading, spacing: 0) {
                    figure
                    RefreshStatus(model: model, state: state).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var alerts: some View {
        let events = ServiceEvent.recentUnique(model.events)
        // Ticks each minute, so "Today" becomes "Yesterday" at midnight.
        return TimelineView(.everyMinute) { clock in
            LazyVStack(alignment: .leading, spacing: 0) {
                if events.isEmpty { NoAlerts(phase: model.alertsPhase) }
                else if model.eventsFailed { Text("Could not refresh. Showing the last alerts.").font(.footnote).foregroundStyle(Theme.warn).padding(.top, 8) }
                ForEach(ServiceEvent.byDay(events), id: \.day) { group in
                    Text(Format.dayHeading(group.day, now: clock.date)).font(.title3.bold()).foregroundStyle(Theme.muted)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 20).padding(.bottom, 12)
                    AlertGroup(events: group.events)
                }
            }
        }
        .padding(.top, 8)
        .onChange(of: events.first?.t, initial: true) { _, latest in
            if let latest, !model.isSample, nav.section == .health { seenAt = max(seenAt, latest) }
        }
        .onChange(of: nav.section) { _, section in
            if section == .health, !model.isSample { seenAt = max(seenAt, events.first?.t ?? 0) }
        }
    }
}
