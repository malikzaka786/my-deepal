import DeepalKit
import Foundation

/// The front seats: what the owner asked for until the car confirms it, and the timer that turns both seats off.
@MainActor @Observable
final class SeatControl {
    @ObservationIgnored private weak var model: CarModel?
    /// Shown in place of the car's report until the car confirms it, fails or stays silent.
    private var wanted: [Seat: SeatSetting] = [:]
    private(set) var timerEnd: Date?

    @ObservationIgnored private var queue: [Seat] = []
    @ObservationIgnored private var sending: Seat?
    @ObservationIgnored private var taps = 0
    /// Modes switched on from here that the car has not reported yet.
    @ObservationIgnored private var started: [Seat: Set<SeatMode>] = [:]
    @ObservationIgnored private var worker: Task<Bool, Never>?
    @ObservationIgnored private var checks: [Seat: Task<Void, Never>] = [:]
    @ObservationIgnored private var alarm: Task<Void, Never>?
    @ObservationIgnored private var expiring = false

    init(model: CarModel) { self.model = model }

    // MARK: Levels

    func level(_ seat: Seat, _ mode: SeatMode) -> Int? {
        wanted[seat]?.level(of: mode) ?? model?.state?.seatLevel(seat, mode)
    }
    func isWaiting(_ seat: Seat) -> Bool { wanted[seat] != nil }

    func tap(_ seat: Seat, _ mode: SeatMode) {
        guard model?.state?.supports(seat, mode) == true else {
            model?.showToast("Your car does not support \(seat.rawValue) seat \(mode.title).", isError: true)
            return
        }
        set(seat, to: .tapping(mode, at: level(seat, mode)))
    }

    func set(_ seat: Seat, to setting: SeatSetting) {
        wanted[seat] = setting
        taps += 1
        checks[seat]?.cancel()
        if !queue.contains(seat) { queue.append(seat) }
        if worker == nil {
            worker = Task {
                let ok = await work()
                if !Task.isCancelled { worker = nil }
                return ok
            }
        }
    }

    /// One request at a time, so an older one can never land after a newer one. False when any failed.
    private func work() async -> Bool {
        var ok = true
        while !queue.isEmpty {
            // A run of taps sends only the level it ends on.
            var last: Int
            repeat {
                last = taps
                try? await Task.sleep(for: .milliseconds(700))
                if Task.isCancelled { return false }
            } while last != taps
            let seat = queue.removeFirst()
            sending = seat
            ok = await send(seat) && ok
            if Task.isCancelled { return false }
            sending = nil
        }
        return ok
    }

    private func send(_ seat: Seat) async -> Bool {
        guard let model, let target = wanted[seat] else { return true }
        let reported = SeatMode.allCases.filter { (model.state?.seatLevel(seat, $0) ?? 0) > 0 }
        let requests = target.requests(for: seat, running: started[seat, default: []].union(reported))
        for request in requests {
            guard wanted[seat] == target else { return true } // Tapped again, and already back in the queue.
            // Before the answer: a request that seems to fail may still have reached the car.
            if let mode = target.mode { started[seat, default: []].insert(mode) }
            let reply = await model.run(request, key: "seat", wait: 8, quiet: true)
            if Task.isCancelled { return false }
            guard reply?.ok == true else {
                if wanted[seat] == target { wanted[seat] = nil }
                model.showToast(reply?.text ?? "\(seat.title) seat request interrupted. Check your car.", isError: true)
                return false
            }
        }
        if wanted[seat] == target { check(seat, target) }
        return true
    }

    /// Asks the car until its report matches. After that the screen shows the report again, whatever it says.
    private func check(_ seat: Seat, _ target: SeatSetting) {
        checks[seat] = Task {
            for delay in [3, 6, 12, 20] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, wanted[seat] == target else { return }
                await model?.run(.refresh, quiet: true)
            }
            guard !Task.isCancelled, wanted[seat] == target else { return }
            wanted[seat] = nil
            model?.showToast("\(seat.title) seat not confirmed. Check your car.", isError: true)
        }
    }

    /// A new reading arrived.
    func update(from state: ServiceState) {
        for (seat, target) in wanted where seat != sending && !queue.contains(seat) && state.confirms(target, for: seat) {
            wanted[seat] = nil
            started[seat] = nil
            checks[seat]?.cancel()
        }
    }

    // MARK: Timer

    // The car service has no seat timer, so the phone keeps this one. iOS may not run the app at that moment: a
    // notification then asks the owner to open it, and opening it turns the seats off.

    /// Later than this, the drive the timer was set for is over.
    private static let latest: TimeInterval = 60 * 60
    private static let notice = "seat_timer"

    func setTimer(minutes: Int) {
        // Tests: -fixtureFastTimer counts seconds instead of minutes.
        let fast = AppEnvironment.isFixtureMode && ProcessInfo.processInfo.arguments.contains("-fixtureFastTimer")
        setTimer(until: .now.addingTimeInterval(Double(minutes * (fast ? 1 : 60))))
    }

    private func setTimer(until end: Date) {
        timerEnd = end
        if model?.isSample == false {
            AppEnvironment.store.seatTimerEnd = end
            PushCoordinator.schedule(id: Self.notice, title: "Seat timer finished", body: "Open My Deepal to turn both seats off.",
                                     at: end.addingTimeInterval(60)) // Never shown when the seats went off on time.
        }
        arm(end)
    }

    func clearTimer() {
        alarm?.cancel()
        timerEnd = nil
        forgetTimer()
    }

    /// After a launch, or in the time iOS gives the app in the background.
    func restoreTimer() {
        guard !expiring, model?.isSample == false, let end = AppEnvironment.store.seatTimerEnd, end != timerEnd else { return }
        timerEnd = end
        arm(end)
    }

    /// Waits for the seats to go off when the timer has run out.
    func finishDueTimer() async {
        if expiring || (timerEnd.map { $0 <= .now } ?? false) { await alarm?.value }
    }

    private func arm(_ end: Date) {
        alarm?.cancel()
        alarm = Task {
            try? await Task.sleep(until: .now + .seconds(end.timeIntervalSinceNow), clock: .continuous)
            if !Task.isCancelled { await expire(end) }
        }
    }

    private func expire(_ end: Date) async {
        expiring = true
        defer { expiring = false }
        timerEnd = nil
        guard Date.now.timeIntervalSince(end) < Self.latest else { return forgetTimer() }
        // The saved reading may be from before the seats were switched on.
        if Date.now.timeIntervalSince1970 - Double(model?.state?.updatedAt ?? 0) > 120 { await model?.run(.refresh, quiet: true) }
        for seat in Seat.allCases where SeatMode.allCases.contains(where: { level(seat, $0) ?? 0 > 0 }) { set(seat, to: .off) }
        let ok = await worker?.value ?? true
        guard !Task.isCancelled else { return }
        // After a failure the notification stays, and asks the owner to look.
        if ok { forgetTimer() } else { AppEnvironment.store.seatTimerEnd = nil }
    }

    private func forgetTimer() {
        guard model?.isSample == false else { return }
        AppEnvironment.store.seatTimerEnd = nil
        PushCoordinator.cancel(id: Self.notice)
    }

    func reset() {
        worker?.cancel()
        worker = nil
        checks.values.forEach { $0.cancel() }
        (wanted, queue, started, checks, sending) = ([:], [], [:], [:], nil)
        clearTimer()
    }
}
