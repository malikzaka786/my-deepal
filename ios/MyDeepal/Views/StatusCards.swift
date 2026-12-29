import DeepalKit
import SwiftUI

/// Warning lights that are currently on. Hidden completely when all is clear.
struct WarningsCard: View {
    let state: ServiceState

    var body: some View {
        let active = state.activeWarnings
        if !active.isEmpty || state.keyBatteryLow == true {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("Warning lights")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Theme.warn)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(active.enumerated()), id: \.element.id) { index, kind in
                        if index > 0 { HairlineDivider() }
                        Label(kind.title, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.warn)
                    }
                    if state.keyBatteryLow == true {
                        if !active.isEmpty { HairlineDivider() }
                        Label("Key fob battery low", systemImage: "key.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.warn)
                    }
                }
            }
            .card(padding: 15, borderTint: Theme.warn)
        }
    }
}

extension ServiceEvent {
    var symbol: String {
        switch id {
        case "charge_started": "powerplug.portrait"
        case "charge_complete": "battery.100percent"
        case "left_unlocked": "lock.open"
        case "left_open": "car.side.front.open"
        case "tire_pressure": "tirepressure"
        case "low_battery": "battery.25percent"
        case "low_fuel": "fuelpump"
        case "key_battery": "key"
        case "cabin_ready": "fan"
        case "connection_lost": "wifi.slash"
        case "oil_service": "drop"
        default: "exclamationmark.triangle"
        }
    }
    /// Good news stays teal, even when the service marks it to break through Focus.
    var tint: Color {
        if ["charge_started", "charge_complete", "cabin_ready"].contains(id) { return .accentColor }
        return isUrgent ? Theme.alarm : Theme.warn
    }
}

/// Home's one-line alert: icon, title and age.
private struct AlertRow: View {
    let event: ServiceEvent

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: event.symbol).font(.title3).foregroundStyle(event.tint).frame(minWidth: 34)
                .accessibilityLabel(event.isUrgent ? "Urgent" : "")
            VStack(alignment: .leading, spacing: 3) {
                Text(AlertText(event).title).font(.callout.weight(.semibold))
                Text(Format.ago(from: event.date).capitalizedFirst).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Chevron()
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { HairlineDivider() }
        .accessibilityElement(children: .combine)
    }
}

/// White card of alerts with inset dividers. `summary` is the short form with tinted icon circles.
struct AlertGroup: View {
    let events: [ServiceEvent]
    var summary = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(events.enumerated()), id: \.element) { index, event in
                if index > 0 { HairlineDivider() }
                AlertGroupRow(event: event, summary: summary)
            }
        }
        .padding(.horizontal, 14)
        .card(padding: 0)
    }
}

private struct AlertGroupRow: View {
    let event: ServiceEvent
    let summary: Bool
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .title3) private var circle = 38.0

    var body: some View {
        let text = AlertText(event)
        HStack(alignment: summary ? .center : .top, spacing: 14) {
            Image(systemName: event.symbol).font(.title3).foregroundStyle(event.tint)
                .frame(width: summary ? circle : circle * 0.74, height: summary ? circle : nil)
                .background { if summary { Circle().fill(event.tint.opacity(0.1)) } }
                .accessibilityLabel(event.isUrgent ? "Urgent" : "")
            VStack(alignment: .leading, spacing: 3) {
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                layout {
                    Text(text.title).font(.callout.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    Text(time).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1).fixedSize()
                }
                if let detail = summary ? text.short : text.full {
                    Text(detail).font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    /// The full list has day headings. The summary has none, so an older alert shows its day instead of a bare time.
    private var time: String {
        if summary, !Calendar.current.isDateInToday(event.date) { return Format.relativeDay(event.date) ?? Format.shortDay(event.date) }
        return event.date.formatted(date: .omitted, time: .shortened)
    }
}

/// The latest two alerts with a link to all of them.
struct RecentAlerts: View {
    let model: CarModel
    let nav: AppNavigation
    var grouped = false

    var body: some View {
        let events = ServiceEvent.recentUnique(model.events)
        VStack(spacing: 0) {
            SectionHeader(title: "Recent alerts", action: events.isEmpty ? nil : "See all \(events.count)") { nav.openHealth(.alerts) }
            if events.isEmpty {
                NoAlerts(phase: model.alertsPhase)
            } else if grouped {
                Button { nav.openHealth(.alerts) } label: { AlertGroup(events: Array(events.prefix(2)), summary: true) }
                    .buttonStyle(.plain)
                    .padding(.top, 4).padding(.horizontal, -6)
            } else {
                ForEach(events.prefix(2), id: \.self) { event in
                    Button { nav.openHealth(.alerts) } label: { AlertRow(event: event) }
                        .buttonStyle(.plain)
                }
            }
        }
    }
}

struct NoAlerts: View {
    let phase: CarModel.AlertsPhase

    var body: some View {
        let (text, symbol) = switch phase {
        case .loading: ("Loading alerts…", "bell")
        case .failed: ("Could not load alerts", "wifi.exclamationmark")
        case .ready: ("No alerts yet", "bell")
        }
        Label(text, systemImage: symbol)
            .font(.callout).foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}
