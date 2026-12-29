import DeepalKit
import SwiftUI

struct RootView: View {
    @Bindable var model: CarModel

    var body: some View {
        if ConfigStore.isCommunity && !model.isConfigured {
            SignInView(model: model, onboarding: true).appAppearance()
        } else {
            Dashboard(model: model)
        }
    }
}

/// Home, Controls, Energy and Health, for the owner's car and for the offline sample.
struct Dashboard: View {
    @Bindable var model: CarModel
    @State private var nav = AppNavigation()
    @State private var opened: Set<AppNavigation.Section> = []
    @Environment(\.scenePhase) private var scenePhase

    /// The dongle is only read while its page is on screen (a drive in progress carries on by itself).
    private var readingDongle: Bool { nav.section == .health && nav.health == .diagnostics && !model.isSample }
    /// `RootScreen` draws the tabs, and a system `TabView` cannot hide its own bar reliably inside a cover.
    /// A tab is built on its first visit and then kept, so its scroll position, date and pushed pages survive.
    @ViewBuilder private func page(_ section: AppNavigation.Section, @ViewBuilder content: () -> some View) -> some View {
        let selected = nav.section == section
        if selected || opened.contains(section) {
            NavigationStack(root: content)
                .opacity(selected ? 1 : 0)
                .allowsHitTesting(selected)
                .accessibilityHidden(!selected)
        }
    }
    private var active: Bool { scenePhase == .active }

    var body: some View {
        ZStack {
            page(.home) { HomeView(model: model, nav: nav) }
            page(.controls) { ControlsView(model: model, nav: nav) }
            page(.energy) { EnergyView(model: model, nav: nav) }
            page(.health) { HealthView(model: model, nav: nav) }
        }
        .onChange(of: nav.section, initial: true) { _, section in opened.insert(section) }
        .modifier(DashboardSession(model: model, showSettings: $nav.showSettings, carVisible: !readingDongle))
        .task(id: active && model.isConfigured && !readingDongle) {
            guard active, model.isConfigured, !readingDongle else { return }
            while !Task.isCancelled {
                await model.energy.refresh()
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
            }
        }
        .onChange(of: readingDongle && active, initial: true) { _, visible in
            if !model.isSample { model.diagnostics.setVisible(visible) }
        }
        .onChange(of: model.focusAlerts, initial: true) { _, focus in
            guard focus else { return }
            nav.openHealth(.alerts) // a tapped notification lands on the alerts list
            model.focusAlerts = false
        }
        .appAppearance()
    }
}
