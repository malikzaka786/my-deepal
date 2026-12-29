import DeepalKit
import SwiftUI

struct HomeView: View {
    @Bindable var model: CarModel
    @Bindable var nav: AppNavigation
    @AppStorage("showTires") private var showTires = false
    @State private var batteryInKWh = false
    @State private var showBatterySetup = false
    @State private var showDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RootScreen(model: model, nav: nav, name: "Home") {
            // Same as tapping "Updated": asks the car. That can take a minute, so it runs on its own and the
            // status row shows its progress while the pull closes on the service's latest copy.
            if model.state?.hasReading == true { Task { await model.run(.refresh) } }
            await model.load()
            await model.energy.refresh(force: true)
        } title: { vehicleMenu } pinned: { pinnedSummary } content: {
            ServiceGate(model: model, nav: nav) { state in
                VStack(spacing: 16) {
                    VStack(spacing: 0) {
                        hero(state)
                        levels(state)
                    }
                    .padding(.bottom, 10)
                    OpeningsNotice(state: state)
                    WarningsCard(state: state)
                    lastDrive
                    RecentAlerts(model: model, nav: nav).id("alerts")
                }
            }
        }
    }

    /// Range and reading age stay at the top while the name, bell and gear scroll away.
    @ViewBuilder private var pinnedSummary: some View {
        if let state = model.state, model.isConfigured, state.hasReading { summary(state) }
    }

    /// The car's name, with the details that no longer have their own row. A popover, because a system `Menu`
    /// covers its own label.
    private var vehicleMenu: some View {
        Button { showDetails = true } label: {
            HStack(spacing: 9) {
                Text(model.vehicleName).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: "chevron.down").font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(Color.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .popover(isPresented: $showDetails, arrowEdge: .top) {
            vehicleDetails.presentationCompactAdaptation(.popover)
        }
        .accessibilityHint("Shows the odometer and vehicle details")
        .accessibilityAddTraits(.isHeader)
    }

    private var vehicleDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let v = model.state?.vehicle {
                let details = [v.series, v.plate].compactMap { $0 }.joined(separator: " · ")
                if !details.isEmpty { Text(details) }
            }
            if let power = model.state?.powerOn { Text(power ? "Power on" : "Power off") }
            if let awake = model.state?.awake { Text(awake ? "Connected" : "Sleeping") }
            if let km = model.state?.odometerKm {
                Button {
                    showDetails = false
                    nav.openHealth(.overview)
                } label: {
                    Label("Odometer " + km.formatted(.number.precision(.fractionLength(0...1))) + " km", systemImage: "gauge.with.dots.needle.33percent")
                        .fontWeight(.semibold).foregroundStyle(Color.accentColor)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .font(.callout)
        .foregroundStyle(Color.primary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 10)
    }

    private func summary(_ state: ServiceState) -> some View {
        let range = state.totalRangeKm ?? state.battery?.rangeKm
        let electricOnly = state.totalRangeKm == nil || (state.fuel?.rangeKm == nil && range == state.battery?.rangeKm)
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    rangeFigure(range, electricOnly)
                    Spacer(minLength: 8)
                    RefreshStatus(model: model, state: state)
                }
                VStack(alignment: .leading, spacing: 0) {
                    rangeFigure(range, electricOnly)
                    RefreshStatus(model: model, state: state).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            if electricOnly { Text("Electric range").font(.callout.weight(.medium)).foregroundStyle(Theme.muted).accessibilityHidden(true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rangeFigure(_ km: Double?, _ electricOnly: Bool) -> some View {
        let name = electricOnly ? "Electric range" : "Total range"
        return Figure(km.map { $0.rounded().formatted(.number.grouping(.never).precision(.fractionLength(0))) + " km" } ?? "—", size: 48)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name + ", " + (km.map { "\(Int($0.rounded())) kilometers" } ?? "not reported"))
    }

    // MARK: Car

    private static let heroHeight: CGFloat = 222

    private func hero(_ state: ServiceState) -> some View {
        let low = TireCorner.anyLow(state.tires, minBar: model.settings?.tireMinBar)
        return ZStack {
            if showTires {
                Button { toggle() } label: {
                    TireStage(state: state, minBar: model.settings?.tireMinBar, height: Self.heroHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tire pressure")
                .accessibilityValue(TireCorner.summary(state.tires, minBar: model.settings?.tireMinBar))
                .accessibilityHint("Shows the car")
                .transition(.opacity)
            } else {
                Button { toggle() } label: {
                    GeometryReader { geo in
                        // The canvas has a clear margin; this makes the car itself fill 90% of the row, right aligned.
                        let canvas = min(geo.size.width * 1.22, 490)
                        VehicleArtwork(openings: state.openings, driverOnRight: state.vehicle?.driverOnRight == true, lock: LockBadge(locked: state.locked))
                            .frame(width: canvas, height: canvas / 1.5)
                            .position(x: geo.size.width / 2 + canvas * 0.025, y: geo.size.height / 2)
                    }
                    .frame(height: Self.heroHeight)
                        .overlay(alignment: .topLeading) {
                            if low {
                                Label("Low tire pressure", systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.alarm)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Silver Deepal S05" + (low ? ". Low tire pressure" : ""))
                .accessibilityValue(LockBadge(locked: state.locked).status)
                .accessibilityHint("Shows tire pressure")
                .transition(.opacity)
            }
        }
        .frame(minHeight: Self.heroHeight) // The same height in both views, so nothing below moves.
        .id("tires")
        // A new alarm opens the pressures once. The owner can still close them.
        .onChange(of: low, initial: true) { _, low in if low { showTires = true } }
    }

    private func toggle() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { showTires.toggle() }
    }

    // MARK: Levels

    private func levels(_ state: ServiceState) -> some View {
        let b = state.battery
        let lowBattery = !state.isPlugged && (b?.percent ?? 100) <= Double(model.settings?.lowBatteryPercent ?? 20)
        let lowFuel = (state.fuel?.percent ?? 100) <= Double(model.settings?.lowFuelPercent ?? 15)
        return VStack(spacing: 24) {
            NavigationLink { ChargingView(model: model) } label: {
                LevelRow(title: state.isCharging ? "Charging" : "Electric", percent: b?.percent, km: b?.rangeKm, low: lowBattery,
                         charging: state.isCharging, minutesToFull: state.isCharging ? b?.minutesToFull : nil) {
                    if state.isCharging { ChargingPlug() } else { Image(systemName: "bolt.fill") }
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens charging")
            if let fuel = state.fuel, fuel.percent != nil || fuel.rangeKm != nil {
                LevelRow(title: "Fuel", tint: Theme.muted, percent: fuel.percent, km: fuel.rangeKm, low: lowFuel) {
                    Image(systemName: "fuelpump.fill")
                }
            }
        }
    }

    // MARK: Last drive

    private var lastDrive: some View {
        let energy = model.energy
        let drives = energy.visits.filter { $0.kind == .drive && ($0.distance ?? 0) > 0 }
        // Prefer a recorded trip. A recovered interval has no real start or end time.
        let drive = drives.first { $0.gap == nil } ?? drives.first
        return VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Last drive", action: "See all") { nav.openDrives() }
            if let drive {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        dateLabel(drive)
                        Spacer(minLength: 8)
                        timeLabel(drive)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        dateLabel(drive)
                        timeLabel(drive)
                    }
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        detailMetric(drive, "Distance", "road.lanes", drive.distance.map(EnergyText.km))
                        VerticalRule()
                        batteryMetric(drive)
                        VerticalRule()
                        detailMetric(drive, "Est. petrol", "fuelpump.fill", drive.fuelPoints.map(energy.log.fuelAmount))
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        detailMetric(drive, "Distance", "road.lanes", drive.distance.map(EnergyText.km))
                        batteryMetric(drive)
                        detailMetric(drive, "Est. petrol", "fuelpump.fill", drive.fuelPoints.map(energy.log.fuelAmount))
                    }
                }
                .padding(.top, 8)
            } else {
                Text(energy.loading ? "Loading history…" : (energy.error ?? "No drives recorded yet."))
                    .font(.callout).foregroundStyle(Theme.muted).frame(minHeight: 44)
            }
        }
        .icePanel(padding: 12)
        .padding(.horizontal, -8)
        .navigationDestination(isPresented: $showBatterySetup) { EnergyCosts(energy: energy) }
    }

    private func detailMetric(_ drive: EnergyVisit, _ title: String, _ symbol: String, _ value: String?) -> some View {
        NavigationLink { VisitDetail(energy: model.energy, id: drive.id) } label: {
            metric(title, symbol, value).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens drive details")
    }

    /// Percent first; a tap swaps to kWh and back. kWh needs the battery size, so without one the tap asks for it.
    private func batteryMetric(_ drive: EnergyVisit) -> some View {
        let log = model.energy.log
        let inKWh = batteryInKWh && log.rate != nil
        let value = drive.hasMeasurement ? (inKWh ? log.amount(drive.points) : EnergyText.percent(drive.points)) : nil
        return Button {
            if log.rate == nil { showBatterySetup = true } else { batteryInKWh.toggle() }
        } label: {
            metric("Battery used", "bolt", value).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(value == nil)
        .accessibilityHint(log.rate == nil ? "Asks for the battery size to show kilowatt hours" : inKWh ? "Shows percent" : "Shows kilowatt hours")
    }

    private func dateLabel(_ drive: EnergyVisit) -> some View {
        let date = drive.gap == nil ? drive.start : drive.end
        return Label((Format.relativeDay(date) ?? date.formatted(.dateTime.day().month(.abbreviated)))
              + (drive.partial ? " · Partial" : ""), systemImage: "calendar")
    }

    private func timeLabel(_ drive: EnergyVisit) -> some View {
        Label(drive.gap == nil
              ? drive.start.formatted(date: .omitted, time: .shortened) + " – " + drive.end.formatted(date: .omitted, time: .shortened)
              : "Recovered distance", systemImage: "clock")
    }

    private func metric(_ title: String, _ symbol: String, _ value: String?) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(symbol == "fuelpump.fill" ? Theme.muted : Color.accentColor)
                Text(title).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
            }
            .font(.footnote.weight(.medium))
            Figure(value ?? "—", size: 22, unit: .callout)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "unavailable")
    }
}

struct VerticalRule: View {
    var body: some View { Rectangle().fill(Theme.muted.opacity(0.28)).frame(width: 0.8).frame(maxHeight: 34) }
}

/// Bar, percentage and range on one line; stacked when text is large. Figures sit in fixed columns, so every row
/// lines up and nothing moves when charging starts or stops.
private struct LevelRow<Icon: View>: View {
    let title: String
    var tint = Color.accentColor
    let percent: Double?
    let km: Double?
    let low: Bool
    var charging = false
    var minutesToFull: Int?
    @ViewBuilder let icon: Icon
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .title3) private var percentWidth = 58.0
    @ScaledMetric(relativeTo: .footnote) private var kmWidth = 52.0
    @ScaledMetric(relativeTo: .title2) private var iconWidth = 30.0

    /// Red on the last two of the six bars, then amber below a higher limit set in Settings.
    private var lastBars: Bool { !charging && (percent ?? 100) <= 100.0 * 2 / 6 }
    private var alert: Color? { lastBars ? Theme.alarm : low ? Theme.warn : nil }

    private var estimate: Int? { minutesToFull.flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        let stacked = size >= .xLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        HStack(spacing: 12) {
            icon.font(.title2).foregroundStyle(alert ?? tint).frame(width: iconWidth)
            layout {
                VStack(alignment: .leading, spacing: 5) {
                    heading
                    LevelTrack(fraction: percent.map { $0 / 100 }, color: alert ?? .accentColor, charging: charging)
                        .padding(.trailing, stacked ? 0 : 10)
                }
                if !stacked { VerticalRule() }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(percent.map(Format.percent) ?? "—").font(.title3.bold()).frame(width: percentWidth, alignment: .leading)
                    Text(km.map(Format.km) ?? "—").font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                        .frame(width: kmWidth, alignment: .trailing)
                }
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([percent.map(Format.percent) ?? "level unavailable", km.map(Format.km) ?? "range unavailable",
                             alert != nil ? "low" : nil, estimate.map { Format.spokenDuration(minutes: $0) + " to full" }]
            .compactMap { $0 }.joined(separator: ", "))
    }

    private var heading: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        return layout {
            Text(title).font(.subheadline.weight(.medium)).fixedSize()
            if !size.isAccessibilitySize { Spacer(minLength: 0) }
            if let estimate {
                Text(Format.duration(minutes: estimate) + " to full").font(.footnote.weight(.medium)).monospacedDigit().minimumScaleFactor(0.7).layoutPriority(1)
            }
        }
        .foregroundStyle(Theme.muted).lineLimit(1)
    }
}

/// An upright plug with a bolt, drawn from two system symbols because there is no single one.
private struct ChargingPlug: View {
    @ScaledMetric(relativeTo: .title2) private var bolt = 9.0

    var body: some View {
        Image(systemName: "powerplug.portrait.fill").overlay {
            Image(systemName: "bolt.fill").resizable().scaledToFit().foregroundStyle(Theme.ground).frame(height: bolt)
        }
        .scaleEffect(1.2)
    }
}

/// The level on a light track: slanted segments at rest, one solid fill with moving arrows while charging.
private struct LevelTrack: View {
    let fraction: Double?
    let color: Color
    let charging: Bool

    var body: some View {
        GeometryReader { geo in
            let fill = geo.size.width * min(max(fraction ?? 0, 0), 1)
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.1))
                // The white arrows need the deeper teal in dark mode.
                Capsule().fill(charging ? Theme.selectedOff : color).frame(width: fill)
                if charging { ChargingArrows(fill: fill) } else { gaps(geo.size) }
            }
            .clipShape(Capsule())
        }
        .frame(height: 8)
    }

    private func gaps(_ size: CGSize) -> some View {
        Path { p in
            for i in 1..<6 {
                let x = size.width * CGFloat(i) / 6
                p.move(to: CGPoint(x: x + 3, y: -1))
                p.addLine(to: CGPoint(x: x - 3, y: size.height + 1))
            }
        }
        .stroke(Theme.ground, lineWidth: 2)
    }
}

/// Three arrows that travel together to the current level, wait, and start again. Always inside the fill.
struct ChargingArrows: View {
    let fill: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 14
    private static let inset: CGFloat = 5
    private static let travel = 1.8
    private static let pause = 0.8

    var body: some View {
        let end = fill - Self.width - Self.inset
        // Too short a fill leaves no room to move, so no arrows.
        if end >= Self.inset + 4 {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { clock in
                let time = clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.travel + Self.pause)
                let part = reduceMotion ? 1 : UnitCurve.easeInOut.value(at: min(time / Self.travel, 1))
                arrows.offset(x: Self.inset + (end - Self.inset) * part)
            }
        }
    }

    private var arrows: some View {
        Path { p in
            for i in 0..<3 {
                let x = CGFloat(i) * 5 + 0.5
                p.move(to: CGPoint(x: x, y: 1.8))
                p.addLine(to: CGPoint(x: x + 2.4, y: 4))
                p.addLine(to: CGPoint(x: x, y: 6.2))
            }
        }
        .stroke(.white, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        .frame(width: Self.width, height: 8)
    }
}
