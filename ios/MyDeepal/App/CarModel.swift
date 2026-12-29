import DeepalKit
import Foundation
import Observation
import LocalAuthentication
import SwiftUI
import WidgetKit
import ActivityKit
import UserNotifications

/// Everything the main screen shows and does. One instance, owned by AppServices.
@MainActor
@Observable
final class CarModel {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var isError: Bool
    }

    // Car
    private(set) var state: ServiceState?
    private(set) var isLoading = false
    private(set) var loadError: String?
    private(set) var loadErrorIsAuth = false
    private(set) var isConfigured = false

    let energy = EnergyModel()
    private(set) var diagnostics = DiagnosticsModel.make()

    // Alerts and settings
    var events: [ServiceEvent] { serviceEvents + oilReminders.map(\.event) }
    private var serviceEvents: [ServiceEvent] = []
    private var oilReminders: [OilReminder] = []
    private(set) var eventsFailed = false
    private var eventsLoaded = false

    /// Why the alert list is empty, when it is.
    enum AlertsPhase { case loading, failed, ready }
    var alertsPhase: AlertsPhase {
        if eventsFailed || (!eventsLoaded && loadError != nil) { return .failed }
        return eventsLoaded || !isConfigured ? .ready : .loading
    }
    private(set) var settings: ServiceSettings?
    private(set) var settingsFailed = false

    // Commands
    private(set) var busy: Set<String> = []
    /// What a control should show while its command is in flight (0/1 for switches, 0...3 for seat levels).
    private(set) var optimistic: [String: Int] = [:]
    var toast: Toast?
    var targetC = 24
    var pinPrompt = false
    var controlAction: ProtectedAction?
    var usesSecureControls: Bool { ConfigStore.isCommunity && !isSample && !AppEnvironment.isFixtureMode }

    var focusAlerts = false

    @ObservationIgnored private var api: (any ServiceAPI)?
    @ObservationIgnored private var store: ConfigStore { AppEnvironment.store }
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    private(set) var climateRequest: ClimateRequest?
    private(set) var stopQueued = false
    private(set) var climateIssue: String?
    @ObservationIgnored private var climateRefresh: Task<Void, Never>?
    /// The last request the car did not confirm in time. Its answer can still come later.
    @ObservationIgnored private var unconfirmedClimate: ClimateRequest?
    @ObservationIgnored private var followUpTask: Task<Void, Never>?
    @ObservationIgnored private var settingsTask: Task<Void, Never>?
    @ObservationIgnored private var pendingPatch: SettingsPatch?
    @ObservationIgnored private var targetEdited = false
    @ObservationIgnored private var didFirstSuccess = false
    @ObservationIgnored private var lockTask: Task<Void, Never>?
    @ObservationIgnored private var justOpened = false
    @ObservationIgnored private var lastOpenRefresh: Date?

    @ObservationIgnored var onFirstSuccess: (() -> Void)?
    @ObservationIgnored var onStateApplied: ((ServiceState, ServiceSettings?) -> Void)?
    @ObservationIgnored var onConfigChanged: (() -> Void)?

    var presets: (heat: Int, cool: Int) {
        if let s = settings { return (s.heatC, s.coolC) }
        let p = store.presets()
        return (p.heatC, p.coolC)
    }

    @ObservationIgnored private(set) lazy var seats = SeatControl(model: self)

    var vehicleName: String { state?.vehicle?.name ?? "My Deepal" }

    /// The last oil change milestone recorded as done, 0 when unknown. Nothing in the app writes it yet.
    static let oilDoneKey = "oilServiceDoneKm"

    private(set) var isSample = false
    private var generation = UUID()

    func explore() {
        isSample = true
        api = FixtureAPI()
        isConfigured = true
        energy.configure(api: api, config: nil)
    }

    // MARK: Setup

    func configure() {
        api = AppEnvironment.makeAPI()
        isConfigured = api != nil
        energy.configure(api: api, config: store.config)
        if let cached = store.cachedState(), state == nil, !AppEnvironment.isFixtureMode {
            state = cached.state
            syncTarget(from: cached.state)
        }
        if !AppEnvironment.isFixtureMode { oilReminders = store.oilReminders }
        if isConfigured { seats.restoreTimer() }
        if !eventsLoaded, !AppEnvironment.isFixtureMode, let cached = store.cachedEvents() {
            serviceEvents = cached
            eventsLoaded = true
        }
    }

    /// After the address or token changed in Settings.
    func reconfigure() async {
        seats.reset()
        stopQueued = false
        climateRequest = nil
        climateIssue = nil
        unconfirmedClimate = nil
        climateRefresh?.cancel()
        lockTask?.cancel()
        lockTask = nil
        targetEdited = false
        configure()
        onConfigChanged?()
        Task { await energy.refresh(force: true) }
        loadError = nil
        settings = nil
        await load()
    }

    // MARK: Reading

    /// Re-reads the state (never wakes the car), plus alerts and settings.
    func load() async {
        guard let api else {
            isConfigured = false
            return
        }
        guard !isLoading else { return }
        let id = generation
        isLoading = true
        defer { if id == generation { isLoading = false } }
        do {
            let config = store.config
            async let alerts: Void = loadEvents(api) // Alongside the state, not after it.
            let fresh = try await api.state()
            guard id == generation, config == store.config else { return }
            loadError = nil
            loadErrorIsAuth = false
            apply(fresh)
            if justOpened { refreshOnOpen() }
            if !didFirstSuccess {
                didFirstSuccess = true
                onFirstSuccess?()
            }
            await loadSettingsIfNeeded(api)
            await alerts
        } catch is CancellationError {
            // A newer refresh replaced this one.
        } catch {
            guard id == generation else { return }
            if ConfigStore.isCommunity && !isSample && (error as? APIError) == .unauthorized {
                await clearOwner()
                return
            }
            loadError = Self.words(error)
            loadErrorIsAuth = (error as? APIError) == .unauthorized || (error as? APIError) == .notConfigured
        }
    }

    /// For a silent push or iOS's own background time: refresh the cache and widgets, and give any reminder that is due.
    func backgroundRefresh() async {
        configure()
        await load()
        await seats.finishDueTimer()
    }

    private func loadEvents(_ api: any ServiceAPI) async {
        let id = generation, config = store.config
        do {
            let results = try await api.events(limit: 100) // All the service keeps.
            guard id == generation, config == store.config else { return }
            serviceEvents = results
            eventsLoaded = true
            eventsFailed = false
            if !isSample, !AppEnvironment.isFixtureMode { store.saveEvents(results) }
        } catch is CancellationError {
        } catch {
            if id == generation, !Task.isCancelled { eventsFailed = true }
        }
    }

    private func loadSettingsIfNeeded(_ api: any ServiceAPI) async {
        guard settings == nil else { return }
        await loadSettings(api)
    }

    func loadSettings(_ api: (any ServiceAPI)? = nil) async {
        guard let api = api ?? self.api else { return }
        do {
            let id = generation
            let s = try await api.settings()
            guard id == generation else { return }
            settings = s
            settingsFailed = false
            if !isSample { store.savePresets(from: s) }
        } catch is CancellationError {
        } catch {
            settingsFailed = true
        }
    }

    /// Only stops repeated requests while switching apps. The service itself wakes the car at most once every
    /// 5 minutes, and between wakes a refresh still reads whatever the car last reported.
    private static let openInterval: TimeInterval = 60

    /// Opening the app asks the car for a new reading, like tapping "Updated", unless the last one is recent.
    /// Nobody asked for this one, so it stays quiet: the reading age already shows whether it worked.
    private func refreshOnOpen() {
        justOpened = false
        guard !isSample, let state, state.session == .ok else { return }
        let now = Date.now
        if state.locked != nil, let read = state.updatedAt, now.timeIntervalSince1970 - TimeInterval(read) < Self.openInterval { return }
        if let last = lastOpenRefresh, now.timeIntervalSince(last) < Self.openInterval { return }
        lastOpenRefresh = now
        Task { await run(.refresh, quiet: true) }
    }

    /// A new reading can arrive without the lock status. The car is awake by then, and within its wake limit the
    /// service answers another refresh by only reading again, so ask a few more times.
    private func readLockAgain() {
        guard lockTask == nil else { return }
        lockTask = Task { [weak self] in
            for delay in [3, 6, 10] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, self.state?.locked == nil else { break }
                await self.run(.refresh, quiet: true)
            }
            if !Task.isCancelled { self?.lockTask = nil }
        }
    }

    /// A lock command makes the known status out of date until the car reports again.
    func forgetLock() { state?.locked = nil }

    func pollWhileVisible() async {
        refreshOnOpen() // From the saved reading, so the car is asked without waiting for the service's copy first.
        justOpened = true // Nothing saved yet: `load` asks once it has a reading.
        await load()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            if Task.isCancelled { break }
            await load()
        }
    }

    private func apply(_ reading: ServiceState) {
        let fresh = reading.keepingLock(from: state)
        remindOfOilChange(fresh.odometerKm, previous: state?.odometerKm)
        state = fresh
        seats.update(from: fresh)
        if let id = climateRequest?.id, !isBusy("climate"), fresh.climate?.failedRequestId == id {
            climateRequest = nil
            climateIssue = "Climate request failed. Check the car."
            climateRefresh?.cancel()
        }
        if let request = climateRequest, !isBusy("climate"), request.confirmed(by: fresh.climate) {
            climateRequest = nil
            climateIssue = nil
            climateRefresh?.cancel()
        }
        if let late = unconfirmedClimate, late.confirmed(by: fresh.climate) {
            unconfirmedClimate = nil
            climateIssue = nil
        }
        syncTarget(from: fresh)
        if !isSample, !AppEnvironment.isFixtureMode, let data = try? JSONEncoder().encode(fresh) {
            store.saveState(json: data)
            WidgetCenter.shared.reloadAllTimelines()
        }
        if !isSample { energy.observe(fresh) }
        onStateApplied?(fresh, settings)
    }

    /// Adds the reminder to the alerts and shows it as a notification, once for each 5,000 km milestone.
    private func remindOfOilChange(_ km: Double?, previous: Double?) {
        guard !isSample else { return }
        let done = UserDefaults.standard.double(forKey: Self.oilDoneKey)
        guard let reminder = OilReminder(odometerKm: km, previousKm: previous, completedKm: done > 0 ? done : nil, sent: oilReminders) else { return }
        oilReminders.append(reminder)
        if !AppEnvironment.isFixtureMode { store.oilReminders = oilReminders }
        PushCoordinator.show(reminder.event)
    }

    private func syncTarget(from s: ServiceState) {
        guard !targetEdited, let t = s.climate?.targetC else { return }
        targetC = min(max(Int(t.rounded()), Command.temperatureRange.lowerBound), Command.temperatureRange.upperBound)
    }

    // MARK: Commands

    func isBusy(_ key: String) -> Bool { busy.contains(key) }

    /// Sends a command, shows progress, then the service's answer in plain words, and applies the returned state.
    /// Returns that answer too, for a caller that shows it somewhere other than the toast.
    @discardableResult
    func run(_ command: Command, key: String? = nil, wait: Int? = nil, showing value: Int? = nil, quiet: Bool = false) async -> (text: String, ok: Bool)? {
        guard let api else {
            let text = "Set the service address and token in Settings first."
            showToast(text, isError: true)
            return (text, false)
        }
        if usesSecureControls, let action = command.protectedAction {
            askControl(action)
            return nil
        }
        let key = key ?? command.type
        guard !busy.contains(key) else { return nil }
        busy.insert(key)
        if let value { optimistic[key] = value }
        defer {
            busy.remove(key)
            optimistic[key] = nil
        }
        let config = store.config
        do {
            if let action = command.protectedAction, !isSample, !AppEnvironment.isFixtureMode {
                try await ControlKey.authenticate(action, context: LAContext())
                guard config == store.config else { return nil }
            }
            let response = try await api.command(command, waitSeconds: wait)
            guard config == store.config else { return nil }
            if command.type == "climate" { climateRequest?.id = response.climateRequestId }
            if case .lock = command { forgetLock() }
            if let newState = response.state { apply(newState) }
            if command.type == "refresh", response.ok, state?.locked == nil { readLockAgain() }
            let text = response.summary(for: command)
            let ok = response.isDone || response.isPending
            if !quiet { showToast(text, isError: !ok) }
            if response.error == .pinRequired { pinPrompt = true }
            if command.type != "climate" && (response.isPending || (["refresh", "chargeLimit", "chargeSchedule"].contains(command.type) && response.isDone)) { scheduleFollowUp() }
            return (text, ok)
        } catch is CancellationError {
            return nil
        } catch {
            let text = Self.words(error)
            if !quiet { showToast(text, isError: true) }
            return (text, false)
        }
    }

    /// The service only adds or removes a charging schedule, so an edit is both, and the new one is sent only after
    /// the car reports the old one gone. The outcome says which of the two happened.
    func replaceChargeSchedule(with window: ChargeWindow, timeZone: String) async -> (text: String, ok: Bool)? {
        guard let old = state?.battery?.schedule?.revision, !isBusy("schedule") else { return nil }
        busy.insert("schedule")
        defer { busy.remove("schedule") }
        let config = store.config
        let removal = Command.chargeSchedule(enabled: false, start: nil, end: nil, timeZone: nil, revision: old)
        guard let removed = await run(removal, key: "battery") else { return nil }
        guard removed.ok else { return ("Schedule not changed. " + removed.text, false) }
        for _ in 0..<8 {
            guard config == store.config else { return nil }
            if let plan = state?.battery?.schedule, plan.enabled == false, let revision = plan.revision {
                let saved = await run(window.command(revision: revision, timeZone: timeZone), key: "battery")
                if saved?.ok == true { return saved }
                return ("The old schedule was removed, but the new one was not saved. " + (saved?.text ?? "Set it again."), false)
            }
            try? await Task.sleep(for: .seconds(5))
            await load()
        }
        return ("The car has not confirmed removing the old schedule, so the new one was not sent. Refresh and check it.", false)
    }

    /// A "pending" answer means the car is still working; look again shortly.
    private func scheduleFollowUp() {
        followUpTask?.cancel()
        followUpTask = Task { [weak self] in
            for delay in [8, 20] {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                await self?.load()
            }
        }
    }

    /// Temperature changes only edit the draft. Only Start, Apply or Stop can send a command.
    func chooseTemperature(_ temperature: Int) {
        targetEdited = true
        targetC = temperature
    }

    func setClimate(on: Bool) async {
        if isBusy("climate") {
            if !on && climateRequest?.on == true { stopQueued = true }
            return
        }
        guard climateRequest == nil || (!on && climateRequest?.on == true) else { return }
        climateRefresh?.cancel()
        climateIssue = nil
        unconfirmedClimate = nil
        let config = store.config
        climateRequest = ClimateRequest(on: on)
        let reply = await run(.climate(on: on, tempC: on ? targetC : nil), key: "climate", wait: 6)
        guard config == store.config, let request = climateRequest else { return }
        if stopQueued {
            stopQueued = false
            climateRequest = nil
            await setClimate(on: false)
            return
        }
        guard reply?.ok == true else {
            climateRequest = nil
            climateIssue = reply?.text ?? "Request interrupted. Check the car."
            return
        }
        guard request.id != nil else {
            climateRequest = nil
            climateIssue = "Request sent. Update the Worker to verify climate changes."
            scheduleFollowUp()
            return
        }
        if request.confirmed(by: state?.climate) {
            climateRequest = nil
            return
        }
        climateRefresh = Task { [weak self] in
            for delay in [5, 6, 10, 15, 25] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, self.climateRequest == request else { return }
                // Ask the car, because the service's saved copy can stay old for minutes. Not awaited: a wake can
                // take a minute, and Stop must become available again in time.
                Task { await self.run(.refresh, quiet: true) }
                await self.load()
            }
            guard !Task.isCancelled, self?.climateRequest == request else { return }
            self?.climateRequest = nil
            self?.unconfirmedClimate = request
            self?.climateIssue = on ? "Start not confirmed. Check the car." : "Stop not confirmed. Check the car, or tap Stop again."
        }
    }

    func setSteeringHeat(on: Bool) async {
        await run(.steeringHeat(on: on), key: "steering", showing: on ? 1 : 0)
    }

    // MARK: Toasts

    func showToast(_ text: String, isError: Bool = false) {
        let t = Toast(text: text, isError: isError)
        toast = t
        AccessibilityNotification.Announcement(text).post()
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 6 : 4))
            if !Task.isCancelled, self?.toast?.id == t.id { self?.toast = nil }
        }
    }

    // MARK: Settings

    /// Applies at once and sends after a short pause, so a stepper held down sends one request.
    func update(_ patch: SettingsPatch) {
        guard var s = settings else { return }
        s.apply(patch)
        settings = s
        if !isSample { store.savePresets(from: s) }
        pendingPatch = (pendingPatch ?? SettingsPatch()).merged(with: patch)
        settingsTask?.cancel()
        settingsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            await self.flushSettings()
        }
    }

    private func flushSettings() async {
        guard let api, let patch = pendingPatch else { return }
        pendingPatch = nil
        do {
            let id = generation
            let saved = try await api.updateSettings(patch)
            guard id == generation else { return }
            if pendingPatch == nil { settings = saved }
            store.savePresets(from: saved)
        } catch is CancellationError {
        } catch {
            showToast("Could not save settings. " + Self.words(error), isError: true)
            await loadSettings()
        }
    }

    /// Opens the popup for a protected action. It fades in by itself, without the system's slide.
    func askControl(_ action: ProtectedAction) {
        guard controlAction == nil else { return }
        withoutAnimation { controlAction = action }
    }

    func savePIN(_ pin: String) async throws {
        guard let api else { throw APIError.notConfigured }
        guard !ConfigStore.isCommunity else { throw APIError.notConfigured }
        if !AppEnvironment.isFixtureMode { try await ControlKey.authenticate(.setup, context: LAContext()) }
        try await api.setPIN(pin)
        state?.hasPin = true
        showToast("PIN saved.")
    }

    // MARK: Sign-in

    func requestLoginCode(contact: APIClient.LoginContact, region: AccountRegion) async throws -> String {
        if ConfigStore.isCommunity {
            return try await APIClient(config: .onboarding).requestLoginCode(contact: contact, region: region)
        }
        guard let api else { throw APIError.notConfigured }
        return try await api.requestLoginCode(contact: contact, region: region)
    }

    private func clearOwner(deleteLocal: Bool = false) async {
        generation = UUID()
        lockTask?.cancel()
        lockTask = nil
        followUpTask?.cancel()
        climateRefresh?.cancel()
        settingsTask?.cancel()
        toastTask?.cancel()
        pendingPatch = nil
        settings = nil
        serviceEvents = []
        oilReminders = []
        eventsLoaded = false
        state = nil
        toast = nil
        climateRequest = nil
        climateIssue = nil
        unconfirmedClimate = nil
        targetC = 24
        targetEdited = false
        stopQueued = false
        optimistic = [:]
        busy = []
        seats.reset()
        isLoading = false
        didFirstSuccess = false
        lastOpenRefresh = nil
        loadError = nil
        focusAlerts = false
        controlAction = nil
        ControlKey.forget()
        store.clearAccess()
        api = nil
        // Expiry and grant rotation sign out the UI but preserve local history.
        // Only the explicit deletion action removes this owner's files and pairing.
        if deleteLocal {
            energy.clearCommunityLog()
            diagnostics.clearOwner()
        } else {
            energy.configure(api: nil, config: nil)
            diagnostics.stop()
        }
        diagnostics = DiagnosticsModel.make()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        WidgetCenter.shared.reloadAllTimelines()
        isConfigured = false
        for activity in Activity<ChargingAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    func signOut() async throws {
        guard ConfigStore.isCommunity, !isSample, let config = store.config else { throw APIError.notConfigured }
        do { try await APIClient(config: config).signOut() }
        catch APIError.unauthorized { /* The service already revoked this grant. */ }
        if config == store.config { await clearOwner(deleteLocal: true) }
    }

    func verifyLogin(code: String, challenge: String?) async throws {
        if ConfigStore.isCommunity, let challenge {
            let result = try await APIClient(config: .onboarding).signIn(code: code, challenge: challenge)
            if store.config != nil { await clearOwner() }
            do { try store.storeAccess(result.access, localScope: result.localScope) }
            catch {
                try? await APIClient(config: ServiceConfig(baseURL: ServiceConfig.communityURL, token: result.access)).signOut()
                throw error
            }
            diagnostics = DiagnosticsModel.make()
            configure()
            onConfigChanged?()
            apply(result.state)
            await load()
            return
        }
        guard let api else { throw APIError.notConfigured }
        let fresh = try await api.verifyLogin(code: code, challenge: challenge)
        apply(fresh)
        loadError = nil
        showToast("Signed in to the car.")
        await load()
    }

    static func words(_ error: any Error) -> String {
        (error as? APIError)?.errorDescription ?? error.localizedDescription
    }
}

extension SettingsPatch {
    /// Later values win; alert switches are combined.
    func merged(with other: SettingsPatch) -> SettingsPatch {
        var m = self
        if let v = other.fullPercent { m.fullPercent = v }
        if let v = other.parkedGraceMin { m.parkedGraceMin = v }
        if let v = other.tireMinBar { m.tireMinBar = v }
        if let v = other.lowBatteryPercent { m.lowBatteryPercent = v }
        if let v = other.lowFuelPercent { m.lowFuelPercent = v }
        if let v = other.heatC { m.heatC = v }
        if let v = other.coolC { m.coolC = v }
        if let v = other.climateMinutes { m.climateMinutes = v }
        if let a = other.alerts { m.alerts = (m.alerts ?? [:]).merging(a) { _, new in new } }
        return m
    }
}
