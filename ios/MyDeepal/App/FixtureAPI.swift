import DeepalKit
import Foundation

/// Offline stand-in for the service: serves the saved responses from ios/Fixtures and never touches a network.
actor FixtureAPI: ServiceAPI {
    private var current: ServiceState
    private var currentSettings: ServiceSettings
    private let variant: String?
    private let scheduleFail: String?
    private var refreshes = 0

    init() {
        func load<T: Decodable>(_ name: String, as type: T.Type) -> T? {
            guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(T.self, from: data)
        }
        var state = load("state", as: ServiceState.self) ?? ServiceState()
        // The fixture is a day old; show it as freshly read so the screen looks the way it does in use.
        let now = Int(Date().timeIntervalSince1970)
        state.updatedAt = now - 130
        state.polledAt = now - 128
        state.climateTimer = .init(status: "idle")
        state.vehicle?.imageUrl = nil // the fixture's address is a dead placeholder; show the symbol fallback at once
        // -fixtureVariant <name> shows the other states of the screen: expired, none, empty, error, stale, alarm,
        // full (a car with no function list, so every control shows) and parked (unplugged, seats in use).
        let args = ProcessInfo.processInfo.arguments
        // -fixtureSeats passenger.vent=3,driver.heat=2 sets the front seats and an 18 degree cabin.
        if let i = args.firstIndex(of: "-fixtureSeats"), i + 1 < args.count {
            state.climate?.insideC = 18
            for part in args[i + 1].split(separator: ",") {
                let pair = part.split(separator: "="), level = pair.last.flatMap { Int($0) }
                switch pair.first {
                case "driver.heat": state.comfort?.seatHeat?.driver = level
                case "driver.vent": state.comfort?.seatVent?.driver = level
                case "passenger.heat": state.comfort?.seatHeat?.passenger = level
                case "passenger.vent": state.comfort?.seatVent?.passenger = level
                default: break
                }
            }
        }
        variant = args.firstIndex(of: "-fixtureVariant").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        switch variant {
        case "expired": state.session = .expired
        case "none": state = ServiceState(); state.session = SessionStatus.none
        case "empty": state = ServiceState(); state.session = .ok; state.vehicle = ServiceState.Vehicle()
        case "stale": state.updatedAt = now - 3 * 3600
        case "running":
            state.climate?.on = true
            state.climate?.targetC = 26
        case "seats":
            state.capabilities?.steeringHeat = true
            state.comfort?.seatHeat?.driver = 2
            state.comfort?.seatVent?.passenger = 3
        case "seatsBoth":
            state.comfort?.seatHeat?.driver = 3
            state.comfort?.seatVent?.driver = 3
        case "noTires": state.tires?.frontRight?.bar = nil
        case "full": state.capabilities = nil
        case "windowConflict", "windowUnknown":
            state.capabilities = nil
            state.openings?.windowsUncertain = true
            state.openings?.windowsConflict = variant == "windowConflict"
            state.openings?.windows = nil
        case "parked":
            state.battery?.charging = false
            state.battery?.chargeState = .unplugged
            state.battery?.plugged = false
            state.battery?.percent = 100
            state.battery?.rangeKm = 166
            state.battery?.minutesToFull = nil
            state.totalRangeKm = 764
            state.awake = false
            state.comfort?.seatVent?.driver = 2
            state.comfort?.seatHeat?.passenger = 1
            state.climate?.outsideC = 31
        case "open", "openRHD":
            if variant == "openRHD" { state.vehicle?.driveSide = "right" }
            state.locked = false
            state.openings?.doors?.driver = true
            if variant == "open" { state.openings?.windows?.frontLeft = true } else { state.openings?.windows?.frontRight = true }
            state.openings?.trunk = true
        case "alarm":
            state.locked = false
            state.battery?.charging = false
            state.battery?.chargeState = .unplugged
            state.battery?.plugged = false
            state.battery?.percent = 14
            state.battery?.rangeKm = 23
            state.totalRangeKm = 621
            state.battery?.minutesToFull = nil
            state.tires?.frontLeft?.bar = 1.9
            state.tires?.frontLeft?.alarm = true
            state.warnings?.abs = true
            state.warnings?.battery12v = true
            state.warnings?.tpms = false
            state.openings?.windows?.frontLeft = true
            state.openings?.trunk = true
            state.climate?.on = true
            state.keyBatteryLow = true
        default: break
        }
        // Home's status mix, on top of any variant: -fixtureLock on|off|none, -fixtureCharging on|off|unplugged (off stays
        // plugged in), -fixtureLevel <percent>|none, -fixtureEstimate <minutes>|none.
        func value(_ key: String) -> String? { args.firstIndex(of: key).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        if let lock = value("-fixtureLock") { state.locked = lock == "none" ? nil : lock == "on" }
        if let charging = value("-fixtureCharging") {
            state.battery?.charging = charging == "on"
            state.battery?.chargeState = charging == "on" ? .chargingAC : charging == "unplugged" ? .unplugged : .plugged
            state.battery?.plugged = charging != "unplugged"
        }
        if let fuel = value("-fixtureFuel").flatMap(Double.init) { state.fuel?.percent = fuel }
        if let level = value("-fixtureLevel") {
            state.battery?.percent = Double(level)
            state.battery?.rangeKm = Double(level).map { $0 * 1.68 }
        }
        // -fixtureSchedule off|on|days|open (no end time)|locked (reported but not editable). -fixtureDays YES lets days be sent.
        // -fixtureScheduleFail add|remove makes that half of a change fail.
        scheduleFail = value("-fixtureScheduleFail")
        if let kind = value("-fixtureSchedule") {
            var plan = ServiceState.ChargeSchedule()
            plan.enabled = kind != "off"
            plan.editable = kind != "locked"
            plan.revision = "fixture"
            if kind != "off" {
                plan.start = "2300"
                plan.end = kind == "open" ? nil : "0600"
                plan.days = kind == "days" ? [1, 3, 5] : nil
                plan.timeZone = "GMT+05:00"
            }
            state.battery?.schedule = plan
            state.capabilities?.chargeSchedule = true
            state.capabilities?.chargeScheduleDays = value("-fixtureDays") == "YES"
        }
        if let minutes = value("-fixtureAge").flatMap(Int.init) { state.updatedAt = now - minutes * 60 }
        if let km = value("-fixtureOdometer") { state.odometerKm = Double(km) } // <km>|none
        if let estimate = value("-fixtureEstimate") { state.battery?.minutesToFull = Int(estimate) }
        state.climate?.reportedAt = state.updatedAt
        state.region = AccountRegion(country: "PK", environment: "release_ase")
        if variant == "charging" {
            state.capabilities?.chargeLimit = true
            state.capabilities?.chargeSchedule = true
            state.battery?.limitPercent = 85
            state.battery?.schedule = try? JSONDecoder().decode(ServiceState.ChargeSchedule.self,
                from: Data(#"{"enabled":false,"editable":true,"revision":"fixture"}"#.utf8))
        }
        current = state
        currentSettings = load("settings", as: ServiceSettings.self) ?? .defaults
    }

    func state() async throws -> ServiceState {
        if variant == "error" { throw APIError.network("Could not reach the service. Check the address in Settings.") }
        return current
    }

    /// lateClimate: the car confirms climate only when asked for a new reading. noClimate: only after the app gave up.
    private var waitingClimate: (id: String, on: Bool, sent: Date)?

    func command(_ command: Command, waitSeconds: Int?) async throws -> CommandResponse {
        try? await Task.sleep(for: .milliseconds(variant == "slow" ? 6000 : 600))
        if variant == "fail" { return CommandResponse(ok: false, result: .failed, message: "The car did not respond.") }
        switch command {
        case let .scheduleClimate(startAt, tempC, minutes):
            current.climateTimer = .init(status: "scheduled", id: UUID().uuidString, startAt: startAt, tempC: tempC, minutes: minutes)
        case .cancelClimateTimer:
            current.climateTimer = .init(status: "idle")
        case let .climate(on, _) where variant == "lateClimate" || variant == "noClimate":
            let id = UUID().uuidString
            waitingClimate = (id, on, .now)
            var response = CommandResponse(ok: true, result: .pending, state: current)
            response.climateRequestId = id
            return response
        case let .climate(on, tempC):
            if !on { current.climateTimer = .init(status: "idle") }
            current.climate?.reportedAt = Int(Date().timeIntervalSince1970) + 1
            current.climate?.on = on
            if let tempC { current.climate?.targetC = Double(tempC) }
        case let .lock(locked): current.locked = locked
        case let .windows(open):
            current.openings?.windows?.frontLeft = open
            current.openings?.windows?.frontRight = open
            current.openings?.windows?.rearLeft = open
            current.openings?.windows?.rearRight = open
        case let .trunk(open): current.openings?.trunk = open
        case let .seatHeat(driver, passenger):
            if let driver { current.comfort?.seatHeat?.driver = driver }
            if let passenger { current.comfort?.seatHeat?.passenger = passenger }
        case let .seatVent(driver, passenger):
            if let driver { current.comfort?.seatVent?.driver = driver }
            if let passenger { current.comfort?.seatVent?.passenger = passenger }
        case let .steeringHeat(on): current.comfort?.steeringWheelHeat = on
        case let .chargeSchedule(enabled, start, end, timeZone, revision, days):
            // The same rules as service/src/charging.mjs: one plan, removed before another is added.
            guard let plan = current.battery?.schedule, plan.revision == revision, plan.enabled != enabled,
                  scheduleFail != (enabled ? "add" : "remove") else {
                return CommandResponse(ok: false, result: .failed, message: "The car refused the command.")
            }
            var next = ServiceState.ChargeSchedule()
            next.enabled = enabled
            next.editable = true
            next.revision = UUID().uuidString
            if enabled { (next.start, next.end, next.timeZone, next.days) = (start, end, timeZone, days) }
            current.battery?.schedule = next
        case .refresh:
            current.updatedAt = Int(Date().timeIntervalSince1970)
            // lateLock: the first new reading comes without the lock status, the next one has it.
            refreshes += 1
            if let waiting = waitingClimate, variant == "lateClimate" || Date.now.timeIntervalSince(waiting.sent) > 65 {
                current.climate?.on = waiting.on
                current.climate?.reportedAt = Int(Date().timeIntervalSince1970)
                current.climate?.confirmedRequestId = waiting.id
                waitingClimate = nil
            }
            if variant == "lateLock", refreshes > 1 { current.locked = true }
        case .chargeLimit, .flash, .horn, .find: break
        }
        var response = CommandResponse(ok: true, result: .success, state: current)
        if command.type == "climate" {
            let id = UUID().uuidString
            current.climate?.confirmedRequestId = id
            response.climateRequestId = id
            response.state = current
        }
        return response
    }

    private var sampleHistory: [EnergyReading]?

    func history() async throws -> [EnergyReading] {
        if variant == "error" { throw APIError.network("No internet connection.") }
        if variant == "empty" || variant == "none" { return [] }
        if let sampleHistory { return sampleHistory }
        let calendar = Calendar.current
        let now = Date()
        if variant == "firstCharge" {
            let row = EnergyReading(t: Int(now.timeIntervalSince1970) - 60, percent: 68, power: false,
                                    charge: .chargingAC, odometerKm: 1055.9)
            sampleHistory = [row]
            return [row]
        }
        if variant == "fuel" {
            let end = Int(now.timeIntervalSince1970)
            func reading(_ minutes: Int, _ km: Double, _ level: Double, _ fuel: Int,
                         on: Bool = false, engine: Bool = false, charge: ChargeState = .unplugged) -> EnergyReading {
                let t = end - minutes * 60
                return EnergyReading(t: t, percent: level, power: on, charge: charge, odometerKm: km,
                                     driveReportedAt: t, fuelPercent: fuel, engineRunning: engine)
            }
            let rows = [
                reading(0, 1055.9, 66, 67),
                reading(6, 1050, 72, 67, on: true),
                reading(12, 1043.5, 76, 67, on: true),
                reading(14, 1043.5, 76, 67),
                reading(42, 1043.5, 66, 67, charge: .chargingAC),
                reading(44, 1043.5, 66, 67),
                reading(50, 1043.5, 66, 23),
                reading(56, 1039, 68, 24, on: true, engine: true),
                reading(60, 1035.1, 70, 24)
            ]
            sampleHistory = rows
            return rows
        }
        // Every kind of drive in one history: EV, mixed, petrol only, partial, and AC charging.
        if variant == "mixed" || variant == "unrated" {
            var rows: [EnergyReading] = [], km = 700.0, level = 80.0, fuel = 95
            let end = Int(now.timeIntervalSince1970)
            func add(_ t: Int, _ power: Bool, _ charge: ChargeState = .unplugged, engine: Bool = false, fuelKnown: Bool = true) {
                guard t <= end else { return }
                rows.append(.init(t: t, percent: level.rounded(), power: power, charge: charge, odometerKm: (km * 10).rounded() / 10,
                                  driveReportedAt: t, fuelPercent: fuelKnown ? fuel : nil, engineRunning: engine))
            }
            func drive(_ start: Int, km distance: Double, battery: Double, fuel used: Int, engine: Bool, fuelKnown: Bool = true) {
                guard start + 2700 <= end else { return }
                add(start - 120, false, fuelKnown: fuelKnown)
                let from = (km, level, fuel)
                for step in 0...8 {
                    let part = Double(step) / 8
                    km = from.0 + distance * part
                    level = from.1 - battery * part
                    fuel = from.2 - Int((Double(used) * part).rounded())
                    add(start + step * 300, step < 8, engine: engine && step < 8, fuelKnown: fuelKnown)
                }
            }
            for day in stride(from: 13, through: 0, by: -1) {
                let midnight = Int(calendar.startOfDay(for: calendar.date(byAdding: .day, value: -day, to: now)!).timeIntervalSince1970)
                drive(midnight + 8 * 3600 + 1200, km: 18 + Double(day % 4), battery: 12, fuel: 0, engine: false)
                if day % 3 == 0 { drive(midnight + 11 * 3600, km: 26.4, battery: 0, fuel: 4, engine: true) }
                if day % 3 == 1 { drive(midnight + 13 * 3600, km: 31, battery: 7, fuel: 2, engine: true) }
                if day % 3 == 2 { drive(midnight + 14 * 3600, km: 9.5, battery: 5, fuel: 0, engine: false, fuelKnown: false) }
                if level < 60 {
                    let start = midnight + 19 * 3600, from = level
                    for step in 0...6 where start + 14_400 <= end {
                        level = from + (80 - from) * Double(step) / 6
                        add(start + step * 2400, false, step < 6 ? .chargingAC : .unplugged)
                    }
                }
            }
            sampleHistory = rows.reversed()
            return sampleHistory ?? []
        }
        if variant == "sparse" {
            // One drive with a report missing in the middle: 15% battery, no petrol.
            let end = Int(now.timeIntervalSince1970)
            func at(_ ago: Int, _ level: Double, _ km: Double, _ power: Bool) -> EnergyReading {
                .init(t: end - ago, percent: level, power: power, charge: .unplugged, odometerKm: km,
                      driveReportedAt: end - ago, fuelPercent: 67, engineRunning: false)
            }
            return [at(0, 60, 1055.9, false), at(1200, 73, 1034, true), at(1320, 75, 1031.5, false)]
        }
        if variant == "recovered" {
            let end = Int(now.timeIntervalSince1970)
            let span = min(8 * 3600, Int(now.timeIntervalSince(calendar.startOfDay(for: now))))
            let start = end - max(10, span)
            let rows: [EnergyReading] = [
                .init(t: end, percent: 60, power: true, charge: .unplugged, odometerKm: 1055.9),
                .init(t: end - 2, percent: 60, power: false, charge: .scheduled, odometerKm: 1055.9),
                .init(t: start + 2, percent: 71, power: false, charge: .unplugged, odometerKm: 1043.4),
                .init(t: start, percent: 71, power: true, charge: .unplugged, odometerKm: 1043.4),
            ]
            sampleHistory = rows
            return rows
        }
        var rows: [EnergyReading] = []
        var km = 1055.9
        // Build backwards so the newest odometer matches the dashboard.
        for day in 0..<14 {
            let base = calendar.date(byAdding: .day, value: -day, to: now)!
            let midnight = calendar.startOfDay(for: base)
            let offset = day == 0 ? min(16 * 3600, Int(now.timeIntervalSince(midnight))) : 18 * 3600
            let end = Int(midnight.timeIntervalSince1970) + offset
            let first = 8 + day % 5
            let second = 5 + day % 3
            let distance = Double(18 + day % 6)
            func add(_ seconds: Int, _ level: Int, _ power: Bool = false, _ charge: ChargeState = .unplugged) {
                let t = end - seconds
                if t >= Int(midnight.timeIntervalSince1970) {
                    rows.append(.init(t: t, percent: Double(level), power: power, charge: charge, odometerKm: km))
                }
            }
            if day == 0 && current.isCharging {
                add(0, 68, false, .chargingAC)
                add(1500, 60, false, .chargingAC)
            } else {
                add(0, 60)
            }
            add(1800, 60)
            add(2800, 60 + second, true)
            km -= 10.4
            add(3000, 60 + second)
            add(5300, 60 + second)
            add(7500, 60 + second + first, true)
            km -= distance
            add(7700, 60 + second + first)
            if day % 2 == 1 {
                add(8300, 60 + second + first, false, .plugged)
                add(9900, 72, false, .chargingDC)
                add(11500, 60, false, .chargingDC)
                add(11600, 60)
            }
        }
        sampleHistory = rows
        return rows
    }

    func events(limit: Int) async throws -> [ServiceEvent] {
        if variant == "slow" { try? await Task.sleep(for: .seconds(20)) }
        if variant == "eventsError" { throw APIError.network("Could not reach the service.") }
        if variant == "noAlerts" { return [] }
        // Worded exactly as service/src/rules.mjs writes them.
        let calendar = Calendar.current, now = Date()
        func at(_ daysAgo: Int, _ hour: Int, _ minute: Int) -> Int {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
            return Int(calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!.timeIntervalSince1970)
        }
        let cut = "Still plugged in. The power may have cut out."
        return [
            ServiceEvent(t: at(0, 6, 43), id: "charge_interrupted", title: "Charging stopped at 82%", body: cut, urgent: true),
            ServiceEvent(t: at(0, 4, 35), id: "charge_started", title: "Charging started", body: "35% · about 3 h 1 min to full", urgent: false),
            ServiceEvent(t: at(2, 7, 20), id: "charge_interrupted", title: "Charging stopped at 89%", body: cut, urgent: true),
            ServiceEvent(t: at(2, 4, 30), id: "charge_started", title: "Charging started", body: "28% · about 3 h 23 min to full", urgent: false),
            ServiceEvent(t: at(4, 7, 22), id: "charge_interrupted", title: "Charging stopped at 81%", body: cut, urgent: true),
            ServiceEvent(t: at(5, 21, 10), id: "left_open", title: "2 things are open", body: "Driver window, Trunk. Parked for 10 minutes.", urgent: true),
            ServiceEvent(t: at(5, 18, 5), id: "charge_complete", title: "Fully charged", body: "99% · 166 km electric + 598 km fuel", urgent: true),
            ServiceEvent(t: at(8, 9, 0), id: "low_fuel", title: "Fuel at 15%", body: "120 km of fuel left.", urgent: false),
        ].filter { $0.t <= Int(now.timeIntervalSince1970) }
    }

    func settings() async throws -> ServiceSettings { currentSettings }

    func updateSettings(_ patch: SettingsPatch) async throws -> ServiceSettings {
        currentSettings.apply(patch)
        return currentSettings
    }

    func setPIN(_ pin: String) async throws { current.hasPin = true }
    func requestLoginCode(contact: APIClient.LoginContact, region: AccountRegion) async throws -> String { "fixture" }
    func verifyLogin(code: String, challenge: String?) async throws -> ServiceState { current }
    func registerDevice(token: String, environment: String, liveActivityStartToken: String?) async throws {}
    func registerLiveActivity(token: String, environment: String?) async throws {}
}
