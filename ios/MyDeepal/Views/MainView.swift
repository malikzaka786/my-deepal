import DeepalKit
import SwiftUI

struct Confirmation: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var actionTitle: String
    var command: Command
    var key: String
}

/// Setup, sign-in, errors and the first read look the same on every screen that shows the car.
struct ServiceGate<Content: View>: View {
    let model: CarModel
    let nav: AppNavigation
    @ViewBuilder var content: (ServiceState) -> Content
    @State private var showSignIn = false

    var body: some View {
        VStack(spacing: 14) { gate }
            .sheet(isPresented: $showSignIn) { SignInView(model: model).appAppearance() }
            #if DEBUG
            .task {
                let args = ProcessInfo.processInfo.arguments
                guard AppEnvironment.isFixtureMode, let s = args.firstIndex(of: "-fixtureSheet"), s + 1 < args.count else { return }
                try? await Task.sleep(for: .seconds(1))
                switch args[s + 1] {
                case "control": model.askControl(.unlock)
                case "settings": nav.showSettings = true
                case "signin": showSignIn = true
                default: break
                }
            }
            #endif
    }

    @ViewBuilder private var gate: some View {
        if !model.isConfigured {
            setupNeeded
        } else if let state = model.state {
            if let error = model.loadError { errorBanner(error, hasData: true) }
            if state.needsSignIn {
                signInBanner(state)
            } else if let last = state.lastError, state.session == .ok, !state.hasReading {
                notice("The service could not read the car yet", detail: last, symbol: "exclamationmark.triangle.fill")
            }
            if state.hasReading { content(state) } else { neverRead(state) }
        } else if let error = model.loadError {
            errorBanner(error, hasData: false)
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Reading the car…").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 200)
            .accessibilityElement(children: .combine)
        }
    }

    private var setupNeeded: some View {
        ContentUnavailableView {
            Label("Not set up yet", systemImage: "antenna.radiowaves.left.and.right")
        } description: {
            Text("Add the service address and app token to start reading the car.")
        } actions: {
            Button("Open Settings") { nav.showSettings = true }.buttonStyle(.borderedProminent)
        }
    }

    private func neverRead(_ state: ServiceState) -> some View {
        ContentUnavailableView {
            Label("No reading yet", systemImage: "car.side")
        } description: {
            Text(state.needsSignIn
                 ? "Sign in to the car and the first reading follows."
                 : "The service has not read the car yet. You can wake it to read now.")
        } actions: {
            if !state.needsSignIn {
                Button {
                    Task { await model.run(.refresh) }
                } label: {
                    if model.isBusy("refresh") { ProgressView() } else { Text("Wake and read") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isBusy("refresh"))
            }
        }
    }

    private func errorBanner(_ text: String, hasData: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(hasData ? "Could not refresh" : "Could not reach the service", systemImage: "wifi.exclamationmark")
                .font(.headline)
                .foregroundStyle(Theme.warn)
            Text(text).font(.subheadline)
            if hasData { Text("Showing the last reading.").font(.footnote).foregroundStyle(Theme.muted) }
            HStack(spacing: 10) {
                Button("Retry") { Task { await model.load() } }.buttonStyle(.borderedProminent)
                if model.loadErrorIsAuth {
                    Button("Settings") { nav.showSettings = true }.buttonStyle(.bordered)
                }
            }
        }
        .card(padding: 15, borderTint: Theme.warn)
        .accessibilityElement(children: .contain)
    }

    private func signInBanner(_ state: ServiceState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                state.session == .expired ? "Signed out of the car" : "Not signed in to the car",
                systemImage: "person.crop.circle.badge.exclamationmark"
            )
            .font(.headline)
            .foregroundStyle(Theme.warn)
            Text(state.session == .expired
                 ? "The car session ended, usually because the maker's app signed in. Signing in here again will sign that app out."
                 : "Sign in with the car account’s email or mobile number to start reading the car.")
            .font(.subheadline)
            Button("Sign in") { showSignIn = true }.buttonStyle(.borderedProminent)
        }
        .card(padding: 15, borderTint: Theme.warn)
    }

    private func notice(_ title: String, detail: String, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(Theme.muted)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(Theme.warn)
        }
        .card(padding: 15, borderTint: Theme.warn)
    }
}

/// Exactly one poller and secure command presenter per dashboard, including previews.
struct DashboardSession: ViewModifier {
    @Bindable var model: CarModel
    @Binding var showSettings: Bool
    let carVisible: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(trigger: model.toast) { _, new in
                guard let new else { return nil }
                return new.isError ? .error : .success
            }
            .sheet(isPresented: $showSettings) { SettingsView(model: model).appAppearance() }
            .fullScreenCover(item: $model.controlAction) { action in
                ControlDialog(model: model, action: action).presentationBackground(.clear)
            }
            .alert("Control PIN needed", isPresented: model.isSample ? .constant(false) : $model.pinPrompt) {
                Button("Open Settings") { showSettings = true }
                Button("Not now", role: .cancel) {}
            } message: {
                Text("Lock, windows and trunk need your 6-digit car PIN. Save it once in Settings.")
            }
            .task(id: scenePhase == .active && carVisible) {
                if scenePhase == .active && carVisible { await model.pollWhileVisible() }
            }
    }
}
