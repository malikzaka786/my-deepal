import Charts
import DeepalKit
import SwiftUI

extension EnergyLog {
    func amount(_ points: Double) -> String {
        if let rate { return rate.kWh(points: points).formatted(.number.precision(.fractionLength(0...2))) + " kWh" }
        return EnergyText.percent(points)
    }

    func money(_ points: Double) -> String? {
        guard let rate, let cost = rate.cost(points: points) else { return nil }
        return cost.formatted(.currency(code: rate.currency))
    }

    func fuelAmount(_ points: Double) -> String {
        if let litres = rate?.litres(points: points) {
            return litres.formatted(.number.precision(.fractionLength(0...2))) + " L"
        }
        return points.formatted(.number.precision(.fractionLength(0...1))) + "% of tank"
    }

    func petrolMoney(_ points: Double) -> String? {
        guard let rate, let cost = rate.petrolCost(points: points) else { return nil }
        return cost.formatted(.currency(code: rate.currency))
    }
}

enum EnergyText {
    static func km(_ km: Double) -> String { km.formatted(.number.precision(.fractionLength(0...1))) + " km" }
    static func percent(_ points: Double) -> String { points.formatted(.number.precision(.fractionLength(0...1))) + "%" }
    static func day(_ date: Date) -> String { Format.relativeDay(date) ?? date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
    static func price(_ value: Decimal) -> String { value.formatted(.number.precision(.fractionLength(0...8))) }
}

/// Overview, Drives and Charging read one date, one period and one kind of summary.
struct EnergyView: View {
    let model: CarModel
    @Bindable var nav: AppNavigation
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.scenePhase) private var phase
    @State private var date = Date.now
    @State private var weekly = false
    @State private var showRate = false
    @State private var showCalendar = false
    @State private var followingToday = true

    private var energy: EnergyModel { model.energy }
    private var log: EnergyLog { energy.log }
    private var component: Calendar.Component { weekly ? .weekOfYear : .day }
    private var period: DateInterval {
        calendar.dateInterval(of: component, for: date) ?? DateInterval(start: date, duration: 86400)
    }
    private var oldest: Date { calendar.date(byAdding: .day, value: -180, to: .now) ?? .now }
    private var title: String {
        if weekly { return (period.start..<period.end.addingTimeInterval(-1)).formatted(.interval.day().month(.abbreviated)) }
        return EnergyText.day(date)
    }

    private var drives: [EnergyVisit] { energy.visits.filter { $0.kind == .drive && $0.overlaps(period) } }
    private var charges: [EnergyVisit] { energy.visits.filter { $0.kind == .charge && $0.overlaps(period) } }

    var body: some View {
        RootScreen(model: model, nav: nav, name: "Energy", subpage: nav.energy.rawValue) {
            await model.load()
            await energy.refresh(force: true)
        } title: { ScreenTitle("Energy") } pinned: {
            SubTabs(options: AppNavigation.EnergyPage.allCases, selection: $nav.energy) { $0.rawValue }
        } content: {
            if !model.isConfigured {
                ContentUnavailableView("Set up your car", systemImage: "car.side", description: Text("Add your service in Settings to load energy history."))
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    controls
                    problems
                    if energy.loading && log.readings.isEmpty {
                        ProgressView("Loading history…").frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        switch nav.energy {
                        case .overview: overview
                        case .drives: drivesPage
                        case .charging: chargingPage
                        }
                    }
                }
                .padding(.top, 8)
            }
        }
        .navigationDestination(isPresented: $showRate) { EnergyCosts(energy: energy) }
        .onChange(of: phase) { _, value in
            if value == .active && followingToday { date = .now }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            if followingToday { date = .now }
        }
        .onChange(of: date) { _, value in followingToday = calendar.isDateInToday(value) }
        .sheet(isPresented: $showCalendar) { calendarSheet }
        #if DEBUG
        .task {
            guard AppEnvironment.isFixtureMode else { return }
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-fixtureWeek") { weekly = true }
            if args.contains("-fixtureRate") { showRate = true }
        }
        #endif
    }

    // MARK: Period

    private var controls: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            HStack(spacing: 0) {
                periodStep(-1)
                Button { showCalendar = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar").foregroundStyle(Theme.muted)
                        Text(title).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Chooses another date")
                periodStep(1)
            }
            .padding(.leading, -12)
            if size < .xxLarge { VerticalRule() }
            HStack(spacing: 0) {
                scope("Day", false)
                scope("Week", true)
            }
        }
    }

    private func scope(_ title: String, _ value: Bool) -> some View {
        let selected = weekly == value
        return Button { weekly = value } label: {
            Text(title).font(.callout.weight(.semibold))
                .foregroundStyle(selected ? Color.accentColor : Theme.muted)
                .padding(.horizontal, 15)
                .frame(minWidth: 58, minHeight: 36)
                .background { if selected { Capsule().fill(Color.accentColor.opacity(0.14)) } }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func periodStep(_ offset: Int) -> some View {
        Button {
            if let next = calendar.date(byAdding: component, value: offset, to: date) {
                date = min(.now, max(oldest, next))
            }
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .tint(Theme.muted)
        .disabled(offset < 0 ? period.start <= oldest : period.end > .now)
        .accessibilityLabel(offset < 0 ? (weekly ? "Previous week" : "Previous day") : (weekly ? "Next week" : "Next day"))
    }

    private var calendarSheet: some View {
        NavigationStack {
            DatePicker("Date", selection: $date, in: calendar.startOfDay(for: oldest)...Date.now, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .padding()
                .navigationTitle(weekly ? "Choose a week" : "Choose a day")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showCalendar = false } }
                    ToolbarItem(placement: .cancellationAction) { Button("Today") { date = .now; showCalendar = false } }
                }
        }
        .presentationDetents([.medium, .large])
        .appAppearance()
    }

    @ViewBuilder private var problems: some View {
        if let error = energy.error {
            VStack(alignment: .leading, spacing: 6) {
                Label("History couldn’t refresh", systemImage: "wifi.exclamationmark").bold()
                Text(error)
                if !energy.visits.isEmpty { Text("Showing saved visits.") }
                Button("Retry") { Task { await energy.refresh(force: true) } }.frame(minHeight: 44)
            }
            .font(.subheadline)
            .card(borderTint: Theme.warn)
        }
        if let error = energy.storageError { Text(error).foregroundStyle(Theme.warn) }
    }

    // MARK: Overview

    @ViewBuilder private var overview: some View {
        let mileage = log.mileage(in: period)
        let driven = EnergySummary(drives, in: period), charged = EnergySummary(charges, in: period)
        hero("Distance driven", mileage?.distance.map(EnergyText.km) ?? "—")
        if let m = mileage {
            Label(m.first == m.latest ? EnergyText.km(m.latest)
                    : m.first.formatted(.number.precision(.fractionLength(0...1))) + " → " + EnergyText.km(m.latest),
                  systemImage: "gauge.with.dots.needle.33percent")
                .font(.callout).foregroundStyle(Theme.muted).monospacedDigit()
                .accessibilityLabel("Odometer from \(EnergyText.km(m.first)) to \(EnergyText.km(m.latest))")
            if m.distance == nil && m.first != m.latest { Text("The odometer went backwards. Check the readings.").font(.footnote).foregroundStyle(Theme.warn) }
        } else {
            Text("No odometer readings in this period.").font(.callout).foregroundStyle(Theme.muted)
        }
        VStack(alignment: .leading, spacing: 14) {
            Text("Battery activity").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            // One scale for both, so the longer bar is the larger amount.
            let scale = max(driven.points ?? 0, charged.points ?? 0)
            Button { nav.openDrives() } label: { activity("Used on drives", "bolt.fill", driven, scale, .accentColor) }
            Button { nav.openCharging() } label: { activity("Added by charging", "powerplug.portrait.fill", charged, scale, Theme.mint) }
        }
        .buttonStyle(.plain)
        .icePanel()
        VStack(spacing: 0) {
            HairlineDivider()
            let ev = drives.filter(\.includedInEV)
            let likely = ev.allSatisfy(\.likelyEV)
            let evUse = EnergySummary(ev, in: period)
            linkRow("bolt.car", ev.isEmpty ? "Likely EV drives" : "\(ev.count) " + (likely ? "likely EV " : "EV ") + (ev.count == 1 ? "drive" : "drives"),
                    ev.isEmpty ? "None" : evUse.points.map(log.amount) ?? "Unknown") { nav.openDrives(.electric) }
            ForEach(chargeKinds, id: \.name) { kind in
                linkRow("powerplug.portrait", kind.name, kind.count == 1 ? "1 session" : "\(kind.count) sessions") { nav.openCharging() }
            }
            if chargeKinds.isEmpty { linkRow("powerplug.portrait", "Charging", "No sessions") { nav.openCharging() } }
        }
        refuels
        costs(driven, showPetrol: true)
        let incomplete = (drives + charges).filter(\.incompleteReadings)
        if !incomplete.isEmpty {
            NavigationLink {
                IncompleteReadings(energy: energy, period: period, ids: incomplete.map(\.id))
            } label: {
                InfoRow(symbol: "info.circle", title: "Some readings are incomplete", tint: Theme.warn, titleColor: Theme.warn, chevron: true) { EmptyView() }
            }
            .buttonStyle(.plain)
        }
    }

    private var chargeKinds: [(name: String, count: Int)] {
        let kinds: [(String, Int)] = [
            ("AC charging", charges.filter { $0.chargingMode == .chargingAC }.count),
            ("DC charging", charges.filter { $0.chargingMode == .chargingDC }.count),
            ("Other charging", charges.filter { $0.chargingMode?.isCharging != true }.count),
        ]
        return kinds.filter { $0.1 > 0 }.map { (name: $0.0, count: $0.1) }
    }

    private func activity(_ title: String, _ symbol: String, _ total: EnergySummary, _ scale: Double, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(color).frame(minWidth: 30)
            VStack(alignment: .leading, spacing: 7) {
                ViewThatFits(in: .horizontal) {
                    HStack { activityText(title, total) }
                    VStack(alignment: .leading) { activityText(title, total) }
                }
                LevelBar(fraction: scale > 0 ? (total.points ?? 0) / scale : 0, color: color, height: 11)
            }
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func activityText(_ title: String, _ total: EnergySummary) -> some View {
        Text(title).font(.callout).foregroundStyle(Theme.muted).lineLimit(1)
        Spacer(minLength: 8)
        Text(total.points.map(log.amount) ?? (total.count == 0 ? "None" : "Unknown")).font(.headline).monospacedDigit().lineLimit(1)
    }

    private func linkRow(_ symbol: String, _ title: String, _ value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            InfoRow(symbol: symbol, title: title, chevron: true) { Text(value).font(.headline) }
        }
        .buttonStyle(.plain)
    }

    // MARK: Drives

    @ViewBuilder private var drivesPage: some View {
        filters
        switch nav.drives {
        case .all: batteryDrives(drives)
        case .electric: batteryDrives(drives.filter(\.includedInEV))
        case .petrol: petrolDrives(drives.filter(\.petrolOnly))
        }
    }

    private var filters: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ForEach(AppNavigation.DriveFilter.allCases, id: \.self) { option in
                let selected = nav.drives == option
                Button { nav.drives = option } label: {
                    HStack(spacing: 7) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(selected ? Color.accentColor : Theme.muted)
                        Text(option.rawValue).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(selected ? Color.primary : Theme.muted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                if option != .petrol && size < .xxLarge { Spacer(minLength: 0) }
            }
        }
    }

    @ViewBuilder private func batteryDrives(_ visits: [EnergyVisit]) -> some View {
        let total = EnergySummary(visits, in: period)
        let electric = nav.drives == .electric
        hero("Net battery use", visits.isEmpty ? "—" : total.points.map(log.amount) ?? "—")
        if visits.isEmpty {
            if energy.error == nil && energy.storageError == nil { empty }
            if !electric { refuels }
        } else {
            if weekly && total.points != nil {
                WeekChart(start: period.start, visits: visits, log: log, fuel: false) { open($0) }
            }
            VStack(spacing: 0) {
                HairlineDivider()
                if electric {
                    let count = visits.filter(\.likelyEV).count
                    if count > 0 { fact("bolt.car", "Likely EV drives", "\(count)") }
                    if count < visits.count { fact("checkmark.circle", "Marked EV by you", "\(visits.count - count)") }
                } else {
                    fact("fuelpump.fill", "Estimated petrol", total.fuelPoints.map(log.fuelAmount) ?? "Unknown")
                }
                if let km = total.recoveredKm { fact("info.circle", "Recovered distance", EnergyText.km(km)) }
                if total.gained > 0 {
                    fact("arrow.down", "Observed battery drop", log.amount(total.drawn))
                    fact("arrow.up", "Observed battery gain", log.amount(total.gained))
                }
            }
            notes(total, electric: electric)
            if !electric { refuels }
            costs(total, showPetrol: !electric)
            visitList("Drive history", visits)
            EstimatesLink()
        }
    }

    @ViewBuilder private func notes(_ total: EnergySummary, electric: Bool) -> some View {
        let lines = [
            total.batteryIncomplete || (!electric && total.fuelIncomplete) ? "Some drives have incomplete readings. Totals cover the available observations." : nil,
            total.recoveredUnmeasured ? "Some recovered distance has no measurable battery drop." : nil,
            total.gained > 0 ? "Battery gains may include energy from the petrol engine and braking." : nil,
        ].compactMap { $0 }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    @ViewBuilder private func petrolDrives(_ visits: [EnergyVisit]) -> some View {
        // Petrol used on every drive, so this matches All drives. The list below stays petrol-only.
        let total = EnergySummary(drives, in: period)
        let needsSetup = log.rate?.tankCapacity == nil || log.rate?.fuelPrice == nil
        VStack(alignment: .leading, spacing: 4) {
            hero("Estimated petrol used", total.fuelPoints.map(log.fuelAmount) ?? "—")
            HStack(spacing: 10) {
                Text("Estimated cost").foregroundStyle(Theme.muted)
                Text(total.fuelPoints.flatMap(log.petrolMoney) ?? "—").fontWeight(.semibold)
            }
            .font(.callout).monospacedDigit().accessibilityElement(children: .combine)
        }
        HairlineDivider()
        if visits.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "fuelpump").font(.system(size: 54, weight: .medium)).foregroundStyle(Color.accentColor)
                    .frame(width: 132, height: 132).background(Theme.ice, in: Circle()).accessibilityHidden(true)
                Text("No confirmed petrol-only drives").font(.title3.bold())
                Text(drives.contains(where: \.incompleteReadings) ? "Some drives have incomplete readings."
                     : drives.isEmpty ? "No drives recorded in this period." : "Every recorded drive also used the battery, or couldn’t be confirmed.")
                    .font(.callout).foregroundStyle(Theme.muted)
                Button { nav.drives = .all } label: {
                    HStack(spacing: 6) { Text("Review all drives"); Image(systemName: "chevron.right").font(.subheadline.bold()) }
                        .font(.headline).frame(minHeight: 44)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.vertical, 22)
        } else {
            if weekly { WeekChart(start: period.start, visits: drives, log: log, fuel: true) { open($0) } }
            VStack(spacing: 0) {
                if weekly { HairlineDivider() }
                fact("road.lanes", "Petrol-only distance", EnergySummary(visits, in: period).distance.map(EnergyText.km) ?? "—")
            }
            visitList("Petrol-only drives", visits)
        }
        if needsSetup {
            Button { showRate = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "gearshape").font(.title3).foregroundStyle(Color.accentColor)
                    Text("Fuel tank and petrol price").foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Text("Set up").foregroundStyle(Color.accentColor)
                    Image(systemName: "chevron.right").foregroundStyle(Color.accentColor)
                }
                .font(.callout.weight(.semibold)).icePanel(padding: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        EstimatesLink()
    }

    /// Tapping a bar shows that day.
    private func open(_ day: Date) {
        date = day
        weekly = false
    }

    // MARK: Charging

    @ViewBuilder private var chargingPage: some View {
        let total = EnergySummary(charges, in: period)
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "bolt.fill").font(.title).foregroundStyle(Color.accentColor).frame(minWidth: 30).padding(.top, 4).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                hero("Battery added", total.points.map(log.amount) ?? "—")
                Text(chargeKinds.isEmpty ? "No sessions" : chargeKinds.map {
                    "\($0.count) " + $0.name.replacingOccurrences(of: " charging", with: "") + ($0.count == 1 ? " session" : " sessions")
                }.joined(separator: " · "))
                .font(.callout.weight(.medium)).foregroundStyle(Theme.muted)
            }
        }
        if charges.isEmpty {
            if energy.error == nil && energy.storageError == nil { empty }
        } else {
            VStack(alignment: .leading, spacing: 18) {
                Text("Charge level").font(.title3.bold()).foregroundStyle(Theme.muted).accessibilityAddTraits(.isHeader)
                ForEach(charges) { ChargeInterval(visit: $0) }
            }
            .icePanel()
            visitList("Charging sessions", charges)
        }
        VStack(spacing: 0) {
            Button { showRate = true } label: {
                InfoRow(symbol: "creditcard", title: "Estimated cost", titleColor: .primary, chevron: true) {
                    if log.rate?.price == nil {
                        Text("Set electricity rate").foregroundStyle(Color.accentColor).fontWeight(.medium)
                    } else {
                        Text(total.points.flatMap(log.money) ?? "—").font(.headline)
                    }
                }
            }
            NavigationLink { ChargingView(model: model) } label: {
                InfoRow(symbol: "clock.badge.checkmark", title: "Charge limit and schedule", titleColor: .primary, chevron: true) { EmptyView() }
            }
        }
        .buttonStyle(.plain)
        EstimatesLink()
    }

    // MARK: Pieces

    private func hero(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.callout.weight(.medium)).foregroundStyle(Theme.muted)
            Figure(value, size: 50)
        }
        .accessibilityElement(children: .combine)
    }

    private func fact(_ symbol: String, _ title: String, _ value: String) -> some View {
        InfoRow(symbol: symbol, title: title) { Text(value).font(.headline) }
    }

    /// Costs for the drives in view. A blank price is missing, a zero price is free.
    @ViewBuilder private func costs(_ total: EnergySummary, showPetrol: Bool) -> some View {
        let rate = log.rate
        let missing = rate?.price == nil || (showPetrol && (rate?.fuelPrice == nil || rate?.tankCapacity == nil))
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Energy costs", action: missing ? "Set rates" : "Edit rates") { showRate = true }
            if let rate, total.count > 0, rate.price != nil || rate.fuelPrice != nil {
                let electric = total.points.flatMap { rate.cost(points: $0) }
                let petrol = showPetrol ? total.fuelPoints.flatMap { $0 == 0 ? Decimal.zero : rate.petrolCost(points: $0) } : nil
                let complete = electric != nil && (!showPetrol || petrol != nil) && !total.batteryIncomplete && (!showPetrol || !total.fuelIncomplete)
                fact("bolt", "Electricity" + (rate.price.map { " · \(EnergyText.price($0)) / kWh" } ?? ""), electric.map { $0.formatted(.currency(code: rate.currency)) } ?? "—")
                if showPetrol {
                    fact("fuelpump", "Petrol" + (rate.fuelPrice.map { " · \(EnergyText.price($0)) / L" } ?? ""), petrol.map { $0.formatted(.currency(code: rate.currency)) } ?? "—")
                }
                if showPetrol, electric != nil || petrol != nil {
                    fact("sum", complete ? "Estimated total" : "Known costs", ((electric ?? 0) + (petrol ?? 0)).formatted(.currency(code: rate.currency)))
                }
            }
            if missing {
                Text(showPetrol ? "Add your tank size, electricity price and petrol price to estimate costs." : "Add your electricity price to estimate costs.")
                    .font(.subheadline).foregroundStyle(Theme.muted).padding(.vertical, 10)
                HairlineDivider()
            }
        }
    }

    @ViewBuilder private var refuels: some View {
        let stops = log.possibleRefuels(in: period)
        if !stops.isEmpty {
            VStack(spacing: 10) {
                ForEach(stops) { stop in
                    if stop.id != stops.first?.id { HairlineDivider() }
                    let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
                    layout {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("Possible refuel", systemImage: "fuelpump").font(.subheadline.weight(.semibold))
                            Text("Detected " + stop.id.formatted(.dateTime.weekday().hour().minute()))
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: size >= .xxLarge ? .leading : .trailing, spacing: 3) {
                            Text("\(stop.before)% → \(stop.after)%").font(.subheadline.weight(.semibold))
                            if log.rate?.tankCapacity != nil {
                                Text("Est. " + log.fuelAmount(Double(stop.after - stop.before)) + " added")
                                    .font(.caption).foregroundStyle(Theme.muted)
                            }
                        }.monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }.icePanel(padding: 14)
        }
    }

    private var empty: some View {
        let first = log.readings.first.map { Date(timeIntervalSince1970: TimeInterval($0.t)) }
        let startsHere = first.map { period.start <= $0 && $0 < period.end } == true
        let charging = nav.energy == .charging
        let hasDistance = !charging && (log.mileage(in: period)?.distance ?? 0) > 0
        return VStack(alignment: .leading, spacing: 8) {
            if !charging && nav.drives == .electric {
                Label("No EV drives identified", systemImage: "bolt.car").font(.headline)
                Text("Open a recorded drive to mark it as EV only.").foregroundStyle(Theme.muted)
                Button("Review all drives") { nav.drives = .all }.frame(minHeight: 44)
            } else {
                Label(charging ? "No charges in this period" : (hasDistance ? "Distance without a drive" : "No drives in this period"),
                      systemImage: charging ? "powerplug.portrait" : "car.side").font(.headline)
                Group {
                    if hasDistance {
                        Text("The odometer changed between reports. There isn’t enough trip data to estimate energy use.")
                    } else if let first, startsHere {
                        Text("Your saved history starts \(first.formatted(.dateTime.month(.abbreviated).day().hour().minute())). Earlier activity isn’t included.")
                    } else if first == nil {
                        Text("Waiting for the first vehicle report. Pull down to refresh.")
                    } else {
                        Text(charging ? "Choose another date to see recorded charges." : "Choose another date to see recorded drives.")
                    }
                }.foregroundStyle(Theme.muted)
            }
        }
        .font(.callout)
        .icePanel()
    }

    private func visitList(_ title: String, _ visits: [EnergyVisit]) -> some View {
        let hasRecovery = visits.contains { $0.gap != nil }
        // Keep stationary and one-reading power sessions accessible without
        // letting them obscure the mileage we recovered.
        let other = visits.filter {
            hasRecovery && (($0.distance == nil && !$0.hasMeasurement) || ($0.distance == 0 && $0.points == 0))
        }
        let otherIDs = Set(other.map(\.id))
        return VStack(alignment: .leading, spacing: 2) {
            SectionHeader(title: title)
            VisitRows(energy: energy, period: period, visits: visits.filter { !otherIDs.contains($0.id) }, petrol: nav.energy == .drives && nav.drives == .petrol)
            if !other.isEmpty {
                DisclosureGroup("Other power sessions (\(other.count))") {
                    VisitRows(energy: energy, period: period, visits: other)
                }
                .font(.callout.weight(.medium)).frame(minHeight: 44)
            }
        }
    }
}

private struct VisitRows: View {
    let energy: EnergyModel
    let period: DateInterval
    let visits: [EnergyVisit]
    var petrol = false

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(visits) { visit in
                NavigationLink { VisitDetail(energy: energy, id: visit.id) } label: { row(visit) }.buttonStyle(.plain)
            }
        }
    }

    private func row(_ visit: EnergyVisit) -> some View {
        let log = energy.log
        let points = visit.points(in: period), fuel = visit.fuelPoints(in: period)
        let recovered = visit.gap != nil
        let main: String = if petrol, let fuel { log.fuelAmount(fuel) }
            else if visit.hasMeasurement { log.amount(points) }
            else if let km = visit.distance, km > 0 { EnergyText.km(km) }
            else { "One reading" }
        let detail: String? = if petrol { fuel.flatMap(log.petrolMoney) }
            else if visit.kind == .drive, let fuel, fuel > 0 { log.fuelAmount(fuel) + " petrol" }
            else { nil }
        return HStack(spacing: 14) {
            Image(systemName: visit.kind == .charge ? "powerplug.portrait" : (visit.includedInEV ? "bolt.car" : (visit.petrolOnly ? "fuelpump" : "car.side")))
                .font(.title3).foregroundStyle(Color.accentColor).frame(minWidth: 34).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    text(visit, recovered).fixedSize()
                    Spacer(minLength: 4)
                    amount(main, detail, .trailing).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    text(visit, recovered)
                    amount(main, detail, .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Chevron()
        }
        .monospacedDigit()
        .padding(.vertical, 11)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { HairlineDivider() }
        .accessibilityElement(children: .combine)
    }

    private func text(_ visit: EnergyVisit, _ recovered: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(EnergyText.day(recovered ? visit.end : visit.start) + " · "
                 + (recovered ? "Recovered" : visit.start.formatted(date: .omitted, time: .shortened)))
                .font(.callout.weight(.semibold))
            HStack(spacing: 0) {
                Text(recovered && !visit.hasMeasurement ? visit.batteryLabel + " · Energy unknown" : visit.caption)
                    .foregroundStyle(Theme.muted)
                if visit.partial {
                    Text(" · ").foregroundStyle(Theme.muted).accessibilityHidden(true)
                    Text("Partial").foregroundStyle(Theme.warn)
                }
            }
            .font(.subheadline)
        }
    }

    private func amount(_ main: String, _ detail: String?, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 3) {
            Text(main).font(.headline)
            if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.muted) }
        }
    }
}

/// The visits behind the "incomplete" note.
private struct IncompleteReadings: View {
    let energy: EnergyModel
    let period: DateInterval
    let ids: [EnergyVisit.ID]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("These visits started before the first report, are still in progress, or are missing battery or fuel readings. Totals include only what the car reported.")
                    .font(.callout).foregroundStyle(Theme.muted)
                VisitRows(energy: energy, period: period, visits: energy.visits.filter { ids.contains($0.id) })
            }
            .padding(18)
        }
        .background(AppBackground().ignoresSafeArea())
        .navigationTitle("Incomplete readings")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One session on a 0 to 100% scale.
private struct ChargeInterval: View {
    let visit: EnergyVisit

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(EnergyText.day(visit.start)).font(.callout.weight(.medium))
                Spacer(minLength: 6)
                Text(visit.batteryLabel).font(.headline)
            }
            GeometryReader { geo in
                let a = geo.size.width * min(max(visit.initial, 0), 100) / 100
                let b = geo.size.width * min(max(visit.final, 0), 100) / 100
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.muted.opacity(0.24)).frame(height: 7)
                    Rectangle().fill(Color.accentColor).frame(width: max(0, b - a), height: 7).offset(x: a)
                    ForEach([a, b], id: \.self) { x in
                        Circle().fill(Color.accentColor).overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }
                            .frame(width: 13, height: 13).offset(x: x - 6.5)
                    }
                }
                .frame(height: 13)
            }
            .frame(height: 13)
            GeometryReader { geo in
                ForEach(Array(stride(from: 0, through: 100, by: 20)), id: \.self) { tick in
                    // Centred on the mark, except at the ends where the label would leave the panel.
                    Text("\(tick)%").font(.caption2).foregroundStyle(Theme.muted).fixedSize()
                        .frame(width: 44, alignment: tick == 0 ? .leading : (tick == 100 ? .trailing : .center))
                        .position(x: tick == 0 ? 22 : (tick == 100 ? geo.size.width - 22 : geo.size.width * CGFloat(tick) / 100), y: 8)
                }
            }
            .frame(height: 16)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EnergyText.day(visit.start))
        .accessibilityValue("Charged from \(Format.percent(visit.initial)) to \(Format.percent(visit.final))" + (visit.partial ? ", partial reading" : ""))
    }
}

struct EstimatesLink: View {
    var body: some View {
        NavigationLink { EstimatesHelp() } label: {
            HStack(spacing: 12) {
                Image(systemName: "info.circle").font(.title3).frame(minWidth: 32)
                Text("How estimates work")
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .font(.callout.weight(.medium)).foregroundStyle(Theme.muted)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct EstimatesHelp: View {
    var body: some View {
        List {
            Section("Electricity") {
                Text("Costs use each drive’s net battery drop after observed gains. Battery energy carried between drives may affect the estimate.")
            }
            Section("Petrol") {
                Text("Costs use the net fuel gauge drop plus possible refills, with the tank size and price you entered. The car doesn’t report exact litres.")
            }
            Section("Likely EV") {
                Text("The battery fell, the fuel gauge showed no net use and no report showed the engine running. Small fuel use can go undetected, and more so when reports are far apart. Open a drive to correct it.")
            }
            Section("Petrol only") {
                Text("The fuel gauge fell during a complete drive and no report showed the battery falling. Partial, recovered and uncertain drives are never counted.")
            }
            Section("Recorded time") {
                Text("Recorded visits split across days. Recovered distance counts on the day it was reported. The car doesn’t report motor energy or charging losses.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground().ignoresSafeArea())
        .pageHeader("How estimates work")
    }
}

private extension EnergyVisit {
    var caption: String {
        var parts: [String] = []
        if kind == .charge {
            if let chargingMode { parts.append(chargingMode == .chargingDC ? "DC" : "AC") }
            parts.append(batteryLabel)
        } else {
            if evOnly { parts.append("EV only") }
            else if mode == .fuel { parts.append("Used fuel") }
            else if likelyEV { parts.append(DriveFuel.Status.steady.title) }
            else if petrolOnly { parts.append("Petrol only") }
            else if let status = fuel?.status, status != .insufficient { parts.append(status.title) }
            if let distance { parts.append(EnergyText.km(distance)) }
            else { parts.append(batteryLabel) }
        }
        return parts.joined(separator: " · ")
    }

    var batteryLabel: String {
        hasMeasurement || gap != nil ? Format.percent(initial) + " → " + Format.percent(final) : Format.percent(final)
    }
}

/// Seven bars, battery or petrol. Selecting one opens that day.
private struct WeekChart: View {
    let start: Date
    let visits: [EnergyVisit]
    let log: EnergyLog
    let fuel: Bool
    let select: (Date) -> Void
    @Environment(\.calendar) private var calendar
    @State private var selected: Date?

    private struct Day: Identifiable {
        var id: Date
        var value: Double
        var words: String
    }

    private var days: [Day] {
        (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start),
                  let day = calendar.dateInterval(of: .day, for: date) else { return nil }
            if fuel {
                let points = visits.reduce(0) { $0 + ($1.fuelPoints(in: day) ?? 0) }
                return Day(id: date, value: log.rate?.litres(points: points) ?? points, words: log.fuelAmount(points))
            }
            let points = visits.reduce(0) { $0 + $1.points(in: day) }
            return Day(id: date, value: log.rate?.kWh(points: points) ?? points, words: log.amount(points))
        }
    }

    var body: some View {
        Chart(days) { day in
            BarMark(x: .value("Day", day.id, unit: .day), y: .value("Amount", day.value), width: .ratio(0.7))
                .foregroundStyle(Color.accentColor)
                .cornerRadius(5)
                .accessibilityLabel(day.id.formatted(.dateTime.weekday(.wide)))
                .accessibilityValue(day.words)
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true).font(.footnote)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                AxisGridLine()
                AxisValueLabel().font(.footnote)
            }
        }
        .chartXSelection(value: $selected)
        .onChange(of: selected) { _, day in
            if let day, day <= Date.now { select(day) }
        }
        .frame(height: 176)
    }
}

private extension DriveFuel.Status {
    var title: String {
        switch self {
        case .steady: "Likely EV"
        case .changed: "Fuel changed"
        case .engine: "Engine reported"
        case .possibleRefuel: "Possible refuel"
        case .insufficient: "Uncertain"
        }
    }

    var reason: String {
        switch self {
        case .steady: "The battery fell, the fuel gauge showed no net use and no report showed the engine running. The gauge can miss small amounts of fuel."
        case .changed: "The fuel gauge changed during this drive, so it can’t count as EV automatically."
        case .engine: "The car reported the petrol engine running during this interval."
        case .possibleRefuel: "Fuel rose by at least 5 percentage points. A refill can hide fuel used along the way."
        case .insufficient: "Automatic detection needs a battery drop, and fuel readings at the start and end of the drive."
        }
    }
}

struct VisitDetail: View {
    let energy: EnergyModel
    let id: EnergyVisit.ID
    var body: some View {
        Form {
            if let visit = energy.visits.first(where: { $0.id == id }) {
                Section(visit.kind == .charge ? "Charging visit" : (visit.gap == nil ? "Drive" : "Recovered drive")) {
                    LabeledContent("First reading", value: visit.start.formatted(date: .abbreviated, time: .shortened))
                    if visit.end > visit.start {
                        LabeledContent("Last reading", value: visit.end.formatted(date: .abbreviated, time: .shortened))
                    }
                    LabeledContent("Battery", value: visit.batteryLabel)
                    if let gap = visit.gap {
                        LabeledContent("Odometer", value: EnergyText.km(gap.firstKm) + " → " + EnergyText.km(gap.lastKm))
                    }
                    if let km = visit.distance { LabeledContent("Distance", value: EnergyText.km(km)) }
                    if let mode = visit.chargingMode { LabeledContent("Charger", value: mode == .chargingDC ? "DC" : "AC") }
                    if visit.partial { Text("This visit is in progress or has incomplete readings.").foregroundStyle(Theme.warn) }
                    if visit.gap != nil {
                        Text("The odometer changed between reports. This interval may include several trips. Parked use or charging can affect the estimate.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                if visit.hasMeasurement {
                    Section(visit.gap == nil ? "Full visit estimate" : "Estimate between readings") {
                        LabeledContent(visit.kind == .charge ? "Added" : "Net battery use", value: energy.log.amount(visit.points))
                        if visit.kind == .drive && visit.gap == nil {
                            let full = DateInterval(start: visit.start, end: visit.end.addingTimeInterval(1))
                            LabeledContent("Observed battery drop", value: energy.log.amount(visit.batteryDraw(in: full)))
                            LabeledContent("Observed battery gain", value: energy.log.amount(visit.batteryGain(in: full)))
                        }
                        if let cost = energy.log.money(visit.points) { LabeledContent("Electricity", value: cost) }
                        if let distance = visit.distance, distance > 0, !visit.partial {
                            LabeledContent("Per 100 km", value: energy.log.amount(visit.points * 100 / distance))
                        }
                    }
                } else if visit.gap != nil {
                    Text("Battery level stayed the same or increased. Battery use is unknown.")
                } else {
                    Text("Estimating energy needs at least two battery readings.")
                }
                if let fuel = visit.fuel {
                    Section {
                        if let first = fuel.first, let last = fuel.last, visit.start != visit.end || first != last {
                            LabeledContent("Fuel gauge", value: "\(first)% → \(last)%")
                        }
                        if let points = visit.fuelPoints {
                            LabeledContent("Est. petrol used", value: energy.log.fuelAmount(points))
                            if let rate = energy.log.rate {
                                let petrolCost = points == 0 ? Decimal.zero : rate.petrolCost(points: points)
                                if let petrolCost {
                                    LabeledContent("Est. petrol cost", value: petrolCost.formatted(.currency(code: rate.currency)))
                                    if visit.hasMeasurement, let electricity = rate.cost(points: visit.points) {
                                        let total = electricity + petrolCost
                                        LabeledContent(visit.partial ? "Observed cost estimate" : "Est. total cost", value: total.formatted(.currency(code: rate.currency)))
                                        if let km = visit.distance, km > 0, !visit.partial {
                                            LabeledContent("Est. cost per km", value: (total / Decimal(km)).formatted(.currency(code: rate.currency)))
                                        }
                                    }
                                }
                            }
                            if let km = visit.distance, km > 0, !visit.partial, let litres = energy.log.rate?.litres(points: points) {
                                LabeledContent("Est. petrol per 100 km", value: (litres * 100 / km).formatted(.number.precision(.fractionLength(0...1))) + " L")
                            }
                        } else {
                            LabeledContent("Est. petrol used", value: "Unknown")
                        }
                        LabeledContent("Detected", value: visit.petrolOnly ? "Petrol only" : (visit.likelyEV ? DriveFuel.Status.steady : fuel.status).title)
                        Picker("Drive mode", selection: Binding(get: { visit.mode }, set: { energy.setMode(visit, $0) })) {
                            Text("Automatic").tag(EnergyVisit.Mode.automatic)
                            Text("EV only").tag(EnergyVisit.Mode.electric)
                            Text("Used fuel").tag(EnergyVisit.Mode.fuel)
                        }
                    } header: {
                        Text("Fuel and drive mode")
                    } footer: {
                        Text((visit.likelyEV ? DriveFuel.Status.steady : fuel.status).reason + " Fuel amounts and costs are gauge estimates. Your choice overrides the detected drive mode.")
                    }
                }
                if let error = energy.storageError { Text(error).foregroundStyle(Theme.warn) }
            } else {
                Text("This visit is no longer in the saved log.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground().ignoresSafeArea())
        .monospacedDigit()
        .navigationTitle("Visit details")
        .navigationBarTitleDisplayMode(.inline)
    }
}
