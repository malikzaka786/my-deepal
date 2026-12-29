import DeepalKit
import SwiftUI

/// A short list of topics. Each row shows its current value, and opens a page of its own.
struct SettingsView: View {
    let model: CarModel
    @State private var path = Self.startPath
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue
    @Environment(\.dismiss) private var dismiss

    enum Page: String, Hashable { case account, charging, costs, climate, access, dongle, alerts, limits, appearance, service, about }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsForm {
                Section { NavigationLink(value: Page.account) { account } }
                Section("Car") {
                    if model.state?.battery != nil { row(.charging, "Charging", "bolt.car") }
                    row(.costs, "Energy costs", "bolt", model.energy.log.rate?.currency ?? "Set up").disabled(!model.isConfigured)
                    row(.climate, "Climate presets", "fan", model.settings.map { "\($0.heatC)° / \($0.coolC)°" })
                    if hasAccess { row(.access, "Vehicle access", "lock.shield") }
                    row(.dongle, "OBD dongle", "cable.connector", AppServices.shared.diagnostics.isSetUp ? "Set up" : "None")
                }
                Section("Alerts") {
                    row(.alerts, "Notifications", "bell", model.settings.map(alertCount))
                    row(.limits, "Alert limits", "slider.horizontal.3")
                }
                Section("App") {
                    row(.appearance, "Appearance", "circle.lefthalf.filled", (Appearance(rawValue: appearance) ?? .system).title)
                    if !ConfigStore.isCommunity { row(.service, "Service", "server.rack") }
                    row(.about, "About", "info.circle", AboutSettings.version)
                }
            }
            .pageHeader("Settings", back: false) { Button("Done") { dismiss() } }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .account: AccountSettings(model: model)
                case .charging: ChargingView(model: model)
                case .costs: EnergyCosts(energy: model.energy)
                case .climate: ClimateSettings(model: model)
                case .access: AccessSettings(model: model)
                case .dongle: DongleSettings()
                case .alerts: AlertSettings(model: model)
                case .limits: LimitSettings(model: model)
                case .appearance: AppearanceSettings()
                case .service: ServiceAddressSettings(model: model)
                case .about: AboutSettings()
                }
            }
            .task { if model.settings == nil { await model.loadSettings() } }
        }
        .environment(\.inSheet, true)
    }

    /// Hosted accounts confirm with this phone, private services keep a PIN.
    private var hasAccess: Bool {
        guard model.usesSecureControls else { return !ConfigStore.isCommunity }
        let flags = model.state?.secureControls
        return flags?.lock == true || flags?.windows == true || flags?.trunk == true
    }

    private var account: some View {
        HStack(spacing: 14) {
            Image(systemName: "car.side").font(.title3).foregroundStyle(Color.accentColor)
                .frame(width: 46, height: 46)
                .background(Color.accentColor.opacity(0.12), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.vehicleName).font(.headline)
                Text(AccountSettings.status(model)).font(.subheadline)
                    .foregroundStyle(model.state?.session == .expired ? Theme.warn : Theme.muted)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func alertCount(_ settings: ServiceSettings) -> String {
        let all = AlertCatalog.ordered(including: settings.alerts.keys)
        let on = all.count { settings.isAlertOn($0.id) }
        return on == all.count ? "All on" : on == 0 ? "Off" : "\(on) of \(all.count) on"
    }

    private func row(_ page: Page, _ title: String, _ symbol: String, _ value: String? = nil) -> some View {
        NavigationLink(value: page) {
            LabeledContent {
                if let value { Text(value).monospacedDigit() }
            } label: {
                Label(title, systemImage: symbol)
            }
        }
    }

    /// Screenshots: -fixtureSheet settings -fixtureSettings alerts opens on that page.
    private static var startPath: [Page] {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-fixtureSettings"), i + 1 < args.count { return Page(rawValue: args[i + 1]).map { [$0] } ?? [] }
        #endif
        return []
    }
}

/// The look every settings page shares.
struct SettingsForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form { Group { content }.listRowBackground(Theme.surface) }
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 12, for: .scrollContent)
            .background(AppBackground().ignoresSafeArea())
    }
}
