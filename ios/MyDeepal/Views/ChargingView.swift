import DeepalKit
import SwiftUI

/// Live charging on top, the car's own schedule below. The two are read and changed separately: a car can charge
/// with no schedule, and a schedule stays active while the car is unplugged.
struct ChargingView: View {
    let model: CarModel
    @State private var limit = 80.0
    @State private var draft = ChargeWindow()
    @State private var editing = false
    @State private var daysOpened = 0
    @State private var picking: TimeField?
    @State private var confirmation: Choice?
    @State private var feedback: (text: String, ok: Bool)?
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum TimeField { case start, end }

    /// A change waiting for the owner's yes.
    private struct Choice {
        let title: String
        let message: String
        let actionTitle: String
        var role: ButtonRole?
        let send: () async -> (text: String, ok: Bool)?
    }

    private var battery: ServiceState.Battery? { model.state?.battery }
    private var plan: ServiceState.ChargeSchedule? { battery?.schedule }
    private var listed: Bool { model.state?.supports(.chargeLimit) == true }
    private var busy: Bool { model.isBusy("battery") || model.isBusy("schedule") }
    private var locked: Bool { busy || model.state?.session != .ok }
    private var phoneTimeZone: String {
        let offset = TimeZone.current.secondsFromGMT() / 60
        return String(format: "GMT%@%02d:%02d", offset < 0 ? "-" : "+", abs(offset) / 60, abs(offset) % 60)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    ChargingPanel(model: model) { feedback = $0 }
                    if let feedback {
                        Label(feedback.text, systemImage: feedback.ok ? "info.circle" : "exclamationmark.triangle")
                            .foregroundStyle(feedback.ok ? Theme.muted : Theme.warn).font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                    }
                    if busy { ProgressView("Waiting for the car…") }
                    Group {
                        schedule
                        if listed { limitControls }
                        if !listed && !ConfigStore.isCommunity {
                            DisclosureGroup("Experimental charge limit") { limitContent.padding(.top, 10) }
                                .font(.headline).card()
                        }
                    }
                    .disabled(locked)
                }
                .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 24)
            }
            // The days open below the fold on most phones, so bring them and the save button into view.
            .onChange(of: daysOpened) {
                withAnimation(reduceMotion ? nil : .smooth) { proxy.scrollTo(Self.scheduleEnd) }
            }
        }
        .pageHeader("Charging")
        .background(AppBackground().ignoresSafeArea())
        .refreshable { await model.load() }
        .onAppear { limit = Double(max(60, min(100, battery?.limitPercent ?? 80))) }
        // Follow the car's own plan, except while the owner is changing it.
        .onChange(of: plan, initial: true) { if !editing, let saved = ChargeWindow(plan) { draft = saved } }
        .alert(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { item in
            Button(item.actionTitle, role: item.role) {
                feedback = nil
                Task { feedback = await item.send() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text(item.message) }
    }

    // MARK: Schedule

    private var schedule: some View {
        let active = plan?.enabled == true
        return VStack(alignment: .leading, spacing: 6) {
            Label("Scheduled charging", systemImage: "clock")
                .font(.title2.bold())
                .labelStyle(TintedIconLabel())
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                Circle().fill(active ? Color.accentColor : Theme.muted).frame(width: 9, height: 9).padding(.leading, 5)
                Text(active ? "Schedule active" : plan?.enabled == false ? "No active schedule" : "Schedule unavailable")
                    .font(.callout.weight(.medium)).foregroundStyle(active ? Color.accentColor : Theme.muted)
            }
            .accessibilityElement(children: .combine)
            scheduleCard(active: active).padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 14)
        .padding(.horizontal, 3)
    }

    @ViewBuilder private func scheduleCard(active: Bool) -> some View {
        let supported = plan?.editable == true && plan?.revision != nil && model.state?.capabilities?.chargeSchedule == true
        let readable = active ? ChargeWindow(plan) != nil : supported
        VStack(alignment: .leading, spacing: 14) {
            if readable {
                // An active schedule shows its saved values. They change only after Edit schedule.
                if active && !editing {
                    VStack(alignment: .leading, spacing: 14) { form }
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Saved schedule")
                        .accessibilityValue(spoken)
                } else {
                    form
                }
                if supported, let revision = plan?.revision {
                    buttons(active: active, revision: revision).padding(.bottom, 16).id(Self.scheduleEnd).padding(.bottom, -16)
                }
            }
            if !supported {
                Text(active ? "This schedule can’t be changed here. Use Charging in the car."
                     : "This car hasn’t reported a schedule that can be changed here. Check Charging in the car.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .card()
    }

    @ViewBuilder private var form: some View {
        Toggle("Set end time", isOn: $draft.hasEnd.animation(.snappy)).font(.callout.weight(.semibold)).tint(Theme.selectedOff)
        HairlineDivider()
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 10))
        layout {
            timeField(.start, "Start", $draft.start)
            if draft.hasEnd {
                if !size.isAccessibilitySize {
                    Image(systemName: "arrow.right").font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor)
                        .frame(height: 46).accessibilityHidden(true)
                }
                timeField(.end, "End", $draft.end)
            }
        }
        if let summary = draft.summary {
            Label(summary, systemImage: draft.endsNextDay ? "moon" : "sun.max")
                .font(.subheadline.weight(.medium)).foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity)
        }
        HairlineDivider()
        Text("Repeat").font(.callout.weight(.semibold))
        repeatPicker
        if !draft.everyDay { weekdays }
        if let warning {
            Text(warning).font(.footnote).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var spoken: String {
        let until = draft.hasEnd ? "until " + time(draft.end) + (draft.endsNextDay ? " the next day" : "") : "with no end time"
        let days = draft.everyDay ? "every day" : draft.days.sorted().map { Self.dayNames[$0 - 1] }.joined(separator: ", ")
        return "From \(time(draft.start)) \(until), \(days)"
    }

    /// Built from hour and minute, so a clock change today cannot shift it.
    private func date(_ minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
    }
    private func time(_ minutes: Int) -> String { date(minutes).formatted(date: .omitted, time: .shortened) }

    private var daysUnsent: Bool { draft.sentDays?.isEmpty == false && model.state?.capabilities?.chargeScheduleDays != true }

    private var warning: String? {
        if plan?.enabled == true && !editing { return nil }
        switch draft.problem {
        case .tooShort?: return "The end time must be at least 30 minutes after the start."
        case .noDays?: return "Choose at least one day."
        case nil: return daysUnsent ? "Specific days can’t be sent to your car yet. Choose Every day to save." : nil
        }
    }

    private func timeField(_ field: TimeField, _ title: String, _ minutes: Binding<Int>) -> some View {
        let picked = Binding<Date>(
            get: { date(minutes.wrappedValue) },
            set: { minutes.wrappedValue = Calendar.current.component(.hour, from: $0) * 60 + Calendar.current.component(.minute, from: $0) })
        let time = time(minutes.wrappedValue)
        let nextDay = field == .end && draft.endsNextDay
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.subheadline.weight(.semibold))
                if nextDay { Text("Next day").font(.footnote.weight(.medium)).foregroundStyle(Color.accentColor) }
            }
            .lineLimit(1).accessibilityHidden(true)
            Button { picking = field } label: {
                Text(time).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.well, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(title + " time")
            .accessibilityValue(time + (nextDay ? ", next day" : ""))
            .popover(isPresented: Binding(get: { picking == field }, set: { if !$0 { picking = nil } })) {
                DatePicker(title, selection: picked, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel).labelsHidden().padding(.horizontal, 12)
                    .presentationCompactAdaptation(.popover)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var repeatPicker: some View {
        HStack(spacing: 0) {
            ForEach([true, false], id: \.self) { every in
                let selected = draft.everyDay == every
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { draft.everyDay = every }
                    if !every { daysOpened += 1 }
                } label: {
                    Text(every ? "Every day" : "Specific days").font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 8)
                        .foregroundStyle(selected ? .white : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? Theme.selectedOff : .clear, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(Theme.well, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
    }

    private static let scheduleEnd = "scheduleEnd"
    private static let dayNames = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    private var weekdays: some View {
        HStack(spacing: 0) {
            ForEach(1...7, id: \.self) { day in
                let name = Self.dayNames[day - 1]
                let selected = draft.days.contains(day)
                Button { draft.days.formSymmetricDifference([day]) } label: {
                    Text(name.prefix(3)).font(.footnote.weight(.semibold)).fixedSize()
                        .foregroundStyle(selected ? .white : Color.primary)
                        .frame(width: 39, height: 39)
                        .background(selected ? Theme.selectedOff : Theme.well, in: .circle)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Text(name) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large) // Seven circles share one row. Press and hold shows a large label.
    }

    @ViewBuilder private func buttons(active: Bool, revision: String) -> some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        let blocked = draft.problem != nil || daysUnsent
        layout {
            if !active {
                action("Set schedule", filled: true) { confirmSave(replacing: false, revision: revision) }.disabled(blocked)
            } else if editing {
                action("Save changes", filled: true) { confirmSave(replacing: true, revision: revision) }
                    .disabled(blocked || draft == ChargeWindow(plan))
                action("Cancel", filled: false) { stopEditing() }
            } else {
                action("Edit schedule", filled: true) { feedback = nil; editing = true }
                action("Disable schedule", filled: false) {
                    confirmation = Choice(title: "Disable this schedule?",
                        message: "This removes the schedule from the car. A plugged-in car may start charging immediately.",
                        actionTitle: "Disable schedule", role: .destructive) {
                            await model.run(.chargeSchedule(enabled: false, start: nil, end: nil, timeZone: nil, revision: revision), key: "battery")
                        }
                }
            }
        }
    }

    private func action(_ title: String, filled: Bool, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(filled ? .white : Color.primary)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(filled ? Theme.selectedOff : Theme.well, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    private func confirmSave(replacing: Bool, revision: String) {
        let window = draft
        // An edited plan keeps the zone it was saved in, so its hours do not move when the phone travels.
        let zone = (replacing ? plan?.timeZone : nil) ?? phoneTimeZone
        confirmation = Choice(
            title: replacing ? "Save these changes?" : "Schedule charging?",
            message: replacing ? "The car removes the old schedule, then saves the new one. A plugged-in car may charge in between. Keep the app open until it finishes."
                : "Connect the charging cable before the start time." + (window.hasEnd ? "" : " Charging continues until the battery is full."),
            actionTitle: replacing ? "Save changes" : "Send to car") {
                let reply = replacing ? await model.replaceChargeSchedule(with: window, timeZone: zone)
                    : await model.run(window.command(revision: revision, timeZone: zone), key: "battery")
                // Keep the owner's edits on screen after a failure, so they can try again.
                if reply?.ok == true { stopEditing() } else if plan?.enabled != true { editing = false }
                return reply
            }
    }

    private func stopEditing() {
        editing = false
        if let saved = ChargeWindow(plan) { draft = saved }
    }

    // MARK: Limit

    private var limitControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Charge limit", systemImage: "battery.75percent").font(.headline)
            limitContent
        }.card()
    }

    private var limitContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Reported limit", value: battery?.limitPercent.map { "\($0)%" } ?? "Unavailable")
                .font(.subheadline).foregroundStyle(Theme.muted)
            if let timestamp = battery?.limitReportedAt, timestamp != model.state?.updatedAt {
                Text("Limit " + Format.updatedAgo(timestamp)).font(.caption).foregroundStyle(Theme.muted)
            }
            if !listed {
                Text("Your car doesn’t list this feature. It may refuse or ignore a request. Verify any change in the car.")
                    .font(.footnote).foregroundStyle(Theme.warn)
            }
            HStack {
                Text("60%")
                Slider(value: $limit, in: 60...100, step: 5).accessibilityLabel("Requested charge limit")
                    .accessibilityValue("\(Int(limit))%")
                Text("100%")
            }.font(.caption).monospacedDigit()
            Button {
                confirmation = Choice(title: "Set a \(Int(limit))% charge limit?",
                    message: listed ? "Charging may stop when the battery reaches this level." : "This is unverified for your car. Check its charging screen after sending.",
                    actionTitle: "Send to car") { [limit] in await model.run(.chargeLimit(percent: Int(limit), experimental: !listed), key: "battery") }
            } label: { Text("Set limit to \(Int(limit))%").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent).disabled(Int(limit) == battery?.limitPercent)
        }
    }
}

private struct TintedIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon.foregroundStyle(Color.accentColor)
            configuration.title
        }
    }
}

/// Battery, range and live charging on a teal panel. The colours are fixed, so it looks the same in light and dark.
private struct ChargingPanel: View {
    let model: CarModel
    let onRefresh: (((text: String, ok: Bool)?) -> Void)
    @Environment(\.dynamicTypeSize) private var size

    private static let mint = Color(red: 0.5, green: 0.92, blue: 0.7)

    var body: some View {
        let battery = model.state?.battery
        let charging = model.state?.isCharging == true
        let large = size.isAccessibilitySize
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(battery?.percent.map(Format.percent) ?? "—").font(.system(size: 50, weight: .bold)).monospacedDigit()
                Text(battery?.rangeKm.map { Format.km($0) + " electric" } ?? "Range unavailable").font(.body.weight(.medium))
            }
            .accessibilityElement(children: .combine)
            .frame(minHeight: 100, alignment: .top)
            status(battery, charging, large)
            LevelBar(percent: battery?.percent, charging: charging, mint: Self.mint)
            if let state = model.state {
                RefreshStatus(model: model, state: state, tint: .white, onReply: onRefresh)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.vertical, large ? 0 : -8)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)
        .background(alignment: .topTrailing) {
            if !large {
                VehicleArtwork(openings: model.state?.openings, driverOnRight: model.state?.vehicle?.driverOnRight == true)
                    .frame(width: 252).offset(x: 14, y: -10)
            }
        }
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0, green: 0.38, blue: 0.37), Color(red: 0, green: 0.29, blue: 0.29)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(red: 0.4, green: 0.85, blue: 0.77), .clear], center: UnitPoint(x: 0.76, y: 0.06), startRadius: 0, endRadius: 170)
            }
        }
        .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    private func status(_ battery: ServiceState.Battery?, _ charging: Bool, _ large: Bool) -> some View {
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Label {
                Text(charging ? "Charging" : Format.chargeStateWords(battery))
            } icon: {
                Image(systemName: charging ? "powerplug.portrait.fill" : "powerplug.portrait")
                    .foregroundStyle(charging ? Self.mint : .white)
                    .overlay { if model.state?.isPlugged != true && !charging { Slash().stroke(.white, style: StrokeStyle(lineWidth: 1.6, lineCap: .round)) } }
            }
            if !large { Spacer(minLength: 0) }
            if charging, let minutes = battery?.minutesToFull, minutes > 0 {
                Text(Format.duration(minutes: minutes) + " to full").monospacedDigit()
                    .accessibilityLabel(Format.spokenDuration(minutes: minutes) + " to full")
            }
        }
        .font(.subheadline.weight(.medium))
    }

    /// There is no system symbol for a disconnected plug.
    private struct Slash: Shape {
        func path(in rect: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: rect.minX - 2, y: rect.minY + 2))
                p.addLine(to: CGPoint(x: rect.maxX + 2, y: rect.maxY - 2))
            }
        }
    }

    private struct LevelBar: View {
        let percent: Double?
        let charging: Bool
        let mint: Color

        var body: some View {
            GeometryReader { geo in
                let fill = geo.size.width * min(max((percent ?? 0) / 100, 0), 1)
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.3))
                    Capsule().fill(mint).frame(width: fill)
                    // White on mint needs an edge to stay visible.
                    if charging { ChargingArrows(fill: fill).shadow(color: Color(red: 0, green: 0.3, blue: 0.28), radius: 1) }
                }
                .clipShape(Capsule())
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
    }
}
