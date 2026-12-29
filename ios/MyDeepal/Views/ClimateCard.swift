import DeepalKit
import SwiftUI

struct ClimatePanel: View {
    @Bindable var model: CarModel
    let state: ServiceState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size
    @State private var showTimer = false

    private var pending: Bool { model.climateRequest != nil }
    private var stopping: Bool { model.stopQueued || model.climateRequest?.on == false }
    private var current: Bool {
        model.climateIssue == nil && model.loadError == nil && state.climate?.reportedAt != nil &&
            !Format.isStale(state.climate?.reportedAt)
    }
    /// Only a fresh report counts as running. A request in flight does not start the airflow.
    private var reportedOn: Bool { current && state.climate?.on == true }
    private var reportedOff: Bool { current && state.climate?.on == false }
    private var status: String {
        if model.stopQueued { return "Stop queued" }
        if let request = model.climateRequest { return request.on ? "Starting…" : "Stopping…" }
        guard let on = state.climate?.on else { return "Climate unknown" }
        if !current { return on ? "Last on" : "Last off" }
        return on ? "Climate on" : "Climate off"
    }

    var body: some View {
        VStack(spacing: 12) {
            StatusPair {
                HStack(spacing: 10) {
                    if pending {
                        ProgressView()
                    } else {
                        Image(systemName: "fan")
                            .symbolEffect(.rotate, isActive: reportedOn && !reduceMotion)
                            .accessibilityHidden(true)
                    }
                    Text(status)
                }
                .font(.headline)
                .foregroundStyle(pending || reportedOn ? Color.accentColor : Color.primary)
            } trailing: {
                Label("Cabin " + (state.climate?.insideC.map(Format.degrees) ?? "—"), systemImage: "thermometer.medium")
                    .font(.callout.weight(.medium)).foregroundStyle(Theme.muted)
            }
            CabinArtwork(airflow: reportedOn)
                .padding(.horizontal, -18).padding(.vertical, -16)
            target
            HStack(spacing: 12) {
                preset("Heat", temperature: model.presets.heat, symbol: "flame", color: Theme.heat)
                preset("Cool", temperature: model.presets.cool, symbol: "snowflake", color: Theme.cool)
            }
            .disabled(pending)
            buttons
            if let issue = model.climateIssue {
                Label(issue, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.warn)
            } else if pending {
                Text(model.stopQueued ? "Stop will follow the start request." : "Waiting for the car to confirm. This can take a minute.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            } else if let timestamp = state.climate?.reportedAt, timestamp != state.updatedAt || !current {
                Text("Climate " + Format.updatedAgo(timestamp)).font(.footnote).foregroundStyle(Theme.muted)
            }
            timerRow(state.climateTimer)
        }
        .sheet(isPresented: $showTimer) {
            ClimateTimerEditor(model: model, target: model.targetC)
        }
    }

    // MARK: Temperature

    private var target: some View {
        VStack(spacing: 0) {
            HStack(spacing: 34) {
                stepButton("minus", -1)
                Figure("\(model.targetC)°", size: 58).frame(minWidth: 110)
                stepButton("plus", 1)
            }
            Text("Target temperature").font(.callout.weight(.medium)).foregroundStyle(Theme.muted)
        }
        .disabled(pending)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Target temperature")
        .accessibilityValue("\(model.targetC) degrees")
        .accessibilityAdjustableAction { direction in
            guard !pending else { return }
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func step(_ by: Int) {
        let range = Command.temperatureRange
        model.chooseTemperature(min(max(model.targetC + by, range.lowerBound), range.upperBound))
    }

    private func stepButton(_ symbol: String, _ by: Int) -> some View {
        Button { step(by) } label: {
            Image(systemName: symbol).font(.title.weight(.semibold)).frame(width: 60, height: 60).contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .disabled(!Command.temperatureRange.contains(model.targetC + by))
        .sensoryFeedback(.selection, trigger: model.targetC)
    }

    private func preset(_ title: String, temperature: Int, symbol: String, color: Color) -> some View {
        let selected = model.targetC == temperature
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button { model.chooseTemperature(temperature) } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title2).foregroundStyle(color).accessibilityHidden(true)
                Text("\(title) \(temperature)°").font(.headline).monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(Theme.ice, in: shape)
            .overlay { if selected { shape.strokeBorder(color.opacity(0.55), lineWidth: 1.5) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Selects a temperature. Tap Start or Apply to send it.")
    }

    // MARK: Start and stop

    @ViewBuilder private var buttons: some View {
        // Stop stays available unless a fresh report says climate is off, and always during a start.
        let showStop = pending || !reportedOff
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            if !pending {
                Button { Task { await model.setClimate(on: true) } } label: {
                    Label(reportedOn ? "Apply \(model.targetC)°" : (showStop ? "Start" : "Start climate"),
                          systemImage: reportedOn ? "checkmark" : "play.fill")
                }
                .buttonStyle(WideActionStyle())
                .accessibilityHint("Sends \(model.targetC) degrees to the car and turns climate on.")
            }
            if showStop {
                Button { Task { await model.setClimate(on: false) } } label: {
                    Label(pending ? "Stop climate" : "Stop", systemImage: "stop.fill")
                }
                .buttonStyle(WideActionStyle(tint: Theme.alarm, filled: false))
                .disabled(stopping)
                .accessibilityLabel("Stop climate")
                .accessibilityHint("Requests climate off and cancels any pending start.")
            }
        }
    }

    // MARK: Timer

    private func timerRow(_ timer: ServiceState.ClimateTimer?) -> some View {
        let scheduled = timer?.status == "scheduled"
        let title = switch timer?.status {
        case "scheduled": "Scheduled start"
        case "accepted": "Start requested"
        case "unconfirmed": "Start unconfirmed · Check car"
        case "skipped": "Timer skipped · Check car"
        default: "Climate timer"
        }
        return HStack(spacing: 14) {
            Image(systemName: scheduled ? "clock.badge.checkmark" : "clock").font(.title2)
                .foregroundStyle(scheduled ? Color.accentColor : Theme.muted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let timer, let start = timer.startAt, let temp = timer.tempC, let minutes = timer.minutes {
                    let when = Date(timeIntervalSince1970: Double(start))
                    Text(when.formatted(.dateTime.weekday().hour().minute()) + " · \(temp)° · \(minutes) min")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 4)
            if timer == nil {
                Text("Unavailable").font(.callout).foregroundStyle(Theme.muted)
            } else if model.isBusy("climateTimer") {
                ProgressView()
            } else if scheduled, let id = timer?.id {
                Button {
                    Task {
                        await model.run(.cancelClimateTimer(id: id))
                        await model.load()
                    }
                } label: { Text("Cancel").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel("Cancel climate timer")
                .accessibilityHint("Cancels an unsent start. Use Stop to turn off running climate.")
            } else if !scheduled {
                Button { showTimer = true } label: {
                    HStack(spacing: 8) {
                        Text("Set timer")
                        Image(systemName: "chevron.right").font(.subheadline.weight(.semibold))
                    }
                    .frame(minHeight: 44)
                }
                .disabled(pending)
            }
        }
        .buttonStyle(.borderless)
        .font(.callout.weight(.semibold))
        .frame(minHeight: 66)
        .overlay(alignment: .top) { HairlineDivider() }
        .overlay(alignment: .bottom) { HairlineDivider() }
    }
}

/// Unified capsule temperature stepper (− 28° +) with 44pt targets and VoiceOver adjustable support.
struct TargetStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var active = false

    var body: some View {
        HStack(spacing: 0) {
            stepButton("minus") { step(-1) }
                .disabled(value <= range.lowerBound)
            Text("\(value)°")
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(minWidth: 40)
            stepButton("plus") { step(1) }
                .disabled(value >= range.upperBound)
        }
        .background(Theme.well, in: .capsule)
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Target temperature")
        .accessibilityValue("\(value) degrees")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func step(_ by: Int) {
        value = min(max(value + by, range.lowerBound), range.upperBound)
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

private struct ClimateTimerEditor: View {
    let model: CarModel
    @State var target: Int
    @State private var start = Date.now.addingTimeInterval(15 * 60)
    @State private var duration = 15
    @State private var review: Command?
    @Environment(\.dismiss) private var dismiss

    private var startAt: Int { Int(start.timeIntervalSince1970) / 60 * 60 }
    private var summary: String {
        let when = start.formatted(.dateTime.weekday().month().day().hour().minute().timeZone())
        return "\(model.vehicleName) · \(when) · \(target)°C for \(duration) minutes"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Start", selection: $start, in: Date.now...Date.now.addingTimeInterval(86400))
                    HStack {
                        ForEach([10, 20, 30], id: \.self) { minutes in
                            Button("In \(minutes) min") { start = Date.now.addingTimeInterval(Double(minutes * 60)) }
                                .buttonStyle(.bordered)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .font(.subheadline)
                    Picker("Run for", selection: $duration) {
                        ForEach(1...12, id: \.self) { n in Text("\(5*n) min").tag(5*n) }
                    }
                } footer: {
                    Text("One start in the next 24 hours, in your phone’s time zone. The timer works with the app closed.")
                }
                Section("Cabin temperature") {
                    HStack {
                        Button { target = model.presets.heat } label: {
                            Label("Heat \(model.presets.heat)°", systemImage: "flame.fill").frame(maxWidth: .infinity)
                        }.tint(Theme.heat)
                        Button { target = model.presets.cool } label: {
                            Label("Cool \(model.presets.cool)°", systemImage: "snowflake").frame(maxWidth: .infinity)
                        }.tint(Theme.cool)
                    }.buttonStyle(.bordered)
                    LabeledContent("Target") {
                        TargetStepper(value: $target, range: Command.temperatureRange, active: true)
                    }
                }
                Section {
                    Button { review = .scheduleClimate(startAt: startAt, tempC: target, minutes: duration) } label: {
                        Label("Review timer", systemImage: "clock.badge.checkmark").frame(maxWidth: .infinity)
                    }
                    .disabled(startAt < Int(Date.now.timeIntervalSince1970)+60)
                } footer: {
                    if startAt < Int(Date.now.timeIntervalSince1970)+60 {
                        Text("Choose a start at least one minute from now.")
                    } else {
                        Text("Stop also cancels a pending timer. Signing in again clears it. A sleeping car’s last report can be up to 24 hours old. Missing or unsuitable readings can skip a start.")
                    }
                }
            }
            .navigationTitle("Climate timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .confirmationDialog("Schedule climate?", isPresented: Binding(
                get: { review != nil }, set: { if !$0 { review = nil } }), titleVisibility: .visible, presenting: review
            ) { command in
                Button(model.isSample ? "Preview only" : "Schedule once") {
                    dismiss()
                    guard !model.isSample else { return }
                    Task {
                        await model.run(command)
                        await model.load()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(summary + "\n\nOnly schedule for an empty car parked outdoors, locked and powered off. Climate can start without another prompt.")
            }
        }
    }
}
