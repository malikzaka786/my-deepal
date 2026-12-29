import DeepalKit
import SwiftUI
import UIKit

/// Shows a page's controls once the car service's settings are here.
private struct LoadedSettings<Content: View>: View {
    let model: CarModel
    @ViewBuilder var content: (ServiceSettings) -> Content

    var body: some View {
        if let settings = model.settings {
            content(settings)
        } else {
            Section {
                if model.settingsFailed {
                    Label("Could not load these settings", systemImage: "wifi.exclamationmark").foregroundStyle(Theme.warn)
                    Button("Retry") { Task { await model.loadSettings() } }
                } else if model.isConfigured {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading settings…").foregroundStyle(Theme.muted)
                    }
                } else {
                    Label("Set up the car service first.", systemImage: "info.circle").foregroundStyle(Theme.muted)
                }
            }
        }
    }
}

private extension CarModel {
    func binding(_ keyPath: KeyPath<ServiceSettings, Int>, _ patch: @escaping (Int) -> SettingsPatch) -> Binding<Int> {
        Binding(
            get: { self.settings?[keyPath: keyPath] ?? ServiceSettings.defaults[keyPath: keyPath] },
            set: { self.update(patch($0)) }
        )
    }
}

private func stepper(_ title: String, _ value: String, _ binding: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1) -> some View {
    Stepper(value: binding, in: range, step: step) { LabeledContent(title, value: value).monospacedDigit() }
}

// MARK: Account

struct AccountSettings: View {
    let model: CarModel
    @State private var showSignIn = false
    @State private var confirmSignOut = false
    @State private var deleting = false
    @State private var signOutError: String?

    static func status(_ model: CarModel) -> String {
        switch model.state?.session {
        case .ok?: "Signed in"
        case .expired?: "Signed out"
        case SessionStatus.none?: "Not signed in"
        default: "Unknown"
        }
    }

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent("Car session", value: Self.status(model))
                if !ConfigStore.isCommunity {
                    Button("Sign in to the car again") { showSignIn = true }
                } else if model.state?.session == .expired {
                    Button("Sign in again") { showSignIn = true }.disabled(deleting)
                }
            } footer: {
                Text("The car account allows one sign-in at a time. Signing in to the maker's app signs this one out.")
            }
            if ConfigStore.isCommunity {
                Section {
                    Button(deleting ? "Signing out…" : "Sign out and delete data", role: .destructive) { confirmSignOut = true }
                        .disabled(deleting)
                        .confirmationDialog("Delete My Deepal data?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                            Button("Sign out and delete", role: .destructive) { signOut() }
                        } message: {
                            Text("Removes the hosted session, car reports, settings and alerts, plus energy and diagnostics on this phone. Your Changan account stays active.")
                        }
                    if let signOutError { Text(signOutError).foregroundStyle(Theme.alarm) }
                }
            }
        }
        .pageHeader("Account")
        .sheet(isPresented: $showSignIn) { SignInView(model: model).appAppearance() }
    }

    private func signOut() {
        deleting = true
        Task {
            defer { deleting = false }
            do { try await model.signOut() }
            catch { signOutError = CarModel.words(error) }
        }
    }
}

// MARK: Car

struct ClimateSettings: View {
    let model: CarModel

    var body: some View {
        SettingsForm {
            LoadedSettings(model: model) { s in
                Section {
                    stepper("Heat", "\(s.heatC)°", model.binding(\.heatC) { SettingsPatch(heatC: $0) }, in: Command.temperatureRange)
                    stepper("Cool", "\(s.coolC)°", model.binding(\.coolC) { SettingsPatch(coolC: $0) }, in: Command.temperatureRange)
                    stepper("Runs for", "\(s.climateMinutes) min", model.binding(\.climateMinutes) { SettingsPatch(climateMinutes: $0) }, in: 5...60, step: 5)
                } footer: {
                    Text("The Heat and Cool buttons and Siri use these.")
                }
            }
        }
        .pageHeader("Climate presets")
    }
}

struct AccessSettings: View {
    let model: CarModel
    @State private var setupControls = false
    @State private var pin = ""
    @State private var message: String?
    @State private var failed = false
    @State private var saving = false

    var body: some View {
        SettingsForm {
            if model.usesSecureControls {
                Section {
                    Button("Set up control PIN") { withoutAnimation { setupControls = true } }
                } footer: {
                    Text("Verify your Changan PIN on this phone. Face ID or Touch ID confirms each action. Change your PIN in the official app.")
                }
            } else {
                Section {
                    SecureField("6 digits", text: $pin)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .onChange(of: pin) { _, new in
                            let digits = String(new.filter(\.isNumber).prefix(6))
                            if digits != new { pin = digits }
                        }
                        .accessibilityLabel("Car control PIN")
                    Button(action: save) { if saving { ProgressView() } else { Text("Save PIN") } }
                        .disabled(pin.count != 6 || saving)
                    if let message { Text(message).font(.footnote).foregroundStyle(failed ? Theme.alarm : Theme.muted) }
                } header: {
                    Text("Control PIN")
                } footer: {
                    Text((model.state?.hasPin == true ? "A PIN is saved on your service. " : "No PIN saved yet. ")
                         + "Lock, windows and trunk need it. It is checked with the car and kept on your service, not on this phone.")
                }
            }
        }
        .pageHeader("Vehicle access")
        .fullScreenCover(isPresented: $setupControls) {
            ControlDialog(model: model, action: .setup).presentationBackground(.clear)
        }
    }

    private func save() {
        saving = true
        message = nil
        Task {
            do {
                try await model.savePIN(pin)
                pin = ""
                failed = false
                message = "Saved."
            } catch {
                failed = true
                message = CarModel.words(error)
            }
            saving = false
        }
    }
}

struct DongleSettings: View {
    var body: some View {
        let diagnostics = AppServices.shared.diagnostics
        SettingsForm {
            Section {
                LabeledContent("Dongle", value: diagnostics.isSetUp ? "Set up" : "None yet")
                if diagnostics.isSetUp { Button("Forget dongle", role: .destructive) { diagnostics.forgetDongle() } }
            } footer: {
                Text(diagnostics.isSetUp
                     ? "Forgetting it clears saved battery readings and fault codes. Diagnostics, under Health, then asks for a dongle again."
                     : "Set one up under Health, in Diagnostics.")
            }
        }
        .pageHeader("OBD dongle")
    }
}

// MARK: Alerts

struct AlertSettings: View {
    let model: CarModel
    @State private var status = ""
    @Environment(\.scenePhase) private var scenePhase

    private static let groups: [(title: String, ids: [String])] = [
        ("Charging", ["charge_complete", "charge_interrupted", "charge_started"]),
        ("Parked", ["left_unlocked", "left_open"]),
        ("Car health", ["tire_pressure", "warning_light", "low_battery", "low_fuel", "key_battery"]),
    ]

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent("On this iPhone", value: status)
                if let push = model.state?.push { LabeledContent("Car service", value: push ? "Ready" : "Not set up") }
                Button("Open iPhone settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
            } footer: {
                Text("The car service sends the alerts below. This iPhone itself reminds you \(Format.groupedKm(OilReminder.distance)) before an oil change.")
            }
            LoadedSettings(model: model) { s in
                let all = AlertCatalog.ordered(including: s.alerts.keys)
                let grouped = Set(Self.groups.flatMap(\.ids))
                ForEach(Self.groups, id: \.title) { group in
                    Section(group.title) { toggles(all.filter { group.ids.contains($0.id) }) }
                }
                Section("Other") { toggles(all.filter { !grouped.contains($0.id) }) }
            }
        }
        .pageHeader("Notifications")
        // Again on return, because the permission may have changed in iPhone settings.
        .task(id: scenePhase) { status = await PushCoordinator.authorizationText() }
    }

    private func toggles(_ alerts: [AlertInfo]) -> some View {
        ForEach(alerts) { info in
            Toggle(isOn: Binding(
                get: { model.settings?.isAlertOn(info.id) ?? true },
                set: { model.update(SettingsPatch(alerts: [info.id: $0])) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.title)
                    if !info.detail.isEmpty { Text(info.detail).font(.footnote).foregroundStyle(Theme.muted) }
                }
            }
        }
    }
}

struct LimitSettings: View {
    let model: CarModel

    var body: some View {
        SettingsForm {
            LoadedSettings(model: model) { s in
                Section("Battery and fuel") {
                    stepper("Full at", "\(s.fullPercent)%", model.binding(\.fullPercent) { SettingsPatch(fullPercent: $0) }, in: 80...100)
                    stepper("Low battery under", "\(s.lowBatteryPercent)%", model.binding(\.lowBatteryPercent) { SettingsPatch(lowBatteryPercent: $0) }, in: 5...50)
                    stepper("Low fuel under", "\(s.lowFuelPercent)%", model.binding(\.lowFuelPercent) { SettingsPatch(lowFuelPercent: $0) }, in: 5...50)
                }
                Section {
                    stepper("Alert after", "\(s.parkedGraceMin) min", model.binding(\.parkedGraceMin) { SettingsPatch(parkedGraceMin: $0) }, in: 1...120)
                } header: {
                    Text("Left unlocked or open")
                }
                Section("Tires") {
                    stepper("Minimum", Format.barValue(s.tireMinBar) + " bar · " + Format.psi(bar: s.tireMinBar), Binding(
                        get: { Format.psiValue(bar: model.settings?.tireMinBar ?? s.tireMinBar) },
                        set: { model.update(SettingsPatch(tireMinBar: Format.bar(psi: $0))) }
                    ), in: 22...51)
                }
            }
        }
        .pageHeader("Alert limits")
    }
}

// MARK: App

struct AppearanceSettings: View {
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue

    var body: some View {
        SettingsForm {
            Section {
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
        .pageHeader("Appearance")
    }
}

/// Private installations only: overrides the address and token built into the app.
struct ServiceAddressSettings: View {
    let model: CarModel
    private let store = AppEnvironment.store
    @State private var url = AppEnvironment.store.effectiveURLString
    @State private var token = AppEnvironment.store.effectiveToken

    var body: some View {
        SettingsForm {
            Section {
                TextField("Service address", text: $url)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("App token", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save and reconnect") {
                    store.overrideURL = url == store.buildURL ? "" : url
                    store.overrideToken = token == store.buildToken ? "" : token
                    Task { await model.reconfigure() }
                }
                if !store.overrideURL.isEmpty || !store.overrideToken.isEmpty {
                    Button("Use the values built into the app") {
                        store.clearOverrides()
                        url = store.effectiveURLString
                        token = store.effectiveToken
                        Task { await model.reconfigure() }
                    }
                }
            } footer: {
                Text("Overrides the address and token built into the app.")
            }
        }
        .pageHeader("Service")
    }
}

struct AboutSettings: View {
    private static func info(_ key: String) -> String { Bundle.main.infoDictionary?[key] as? String ?? "–" }
    static var version: String { info("CFBundleShortVersionString") }

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent("Version", value: Self.version)
                LabeledContent("Build", value: Self.info("CFBundleVersion"))
                if ConfigStore.isCommunity {
                    Link("Check for updates in TestFlight", destination: URL(string: "https://testflight.apple.com/join/qzq5k8CU")!)
                }
            } footer: {
                Text("My Deepal is an independent app. It is not made, endorsed or supported by Deepal or Changan.")
            }
            Section("Credits") {
                credit("Car connection and top view", "homey-deepal by hrkvalvik, built on ha-deepal-alternative by Sunek0. MIT licence.")
                credit("S05 side view", "ha-deepal-alternative. MIT licence.")
                credit("Fault code descriptions", "dtc-database by Wal33D. MIT licence.")
            }
        }
        .pageHeader("About")
    }

    private func credit(_ title: String, _ source: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(source).font(.footnote).foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .combine)
    }
}
