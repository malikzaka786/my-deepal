import Foundation

public enum Seat: String, CaseIterable, Sendable {
    case driver, passenger
    public var title: String { self == .driver ? "Driver" : "Passenger" }
}

public enum SeatMode: String, CaseIterable, Sendable {
    case vent, heat
    public var title: String { self == .heat ? "heating" : "ventilation" }
}

/// What one front seat should do: heat or ventilate at a level from 1 to 3, or nothing.
public struct SeatSetting: Equatable, Sendable {
    public let mode: SeatMode?
    public let level: Int

    public static let off = SeatSetting(nil, 0)

    public init(_ mode: SeatMode?, _ level: Int) {
        self.mode = level > 0 ? mode : nil
        self.level = mode == nil ? 0 : min(max(level, 0), 3)
    }

    /// The setting after a tap on a mode's button: off, high, medium, low, off. The other mode always ends.
    public static func tapping(_ mode: SeatMode, at level: Int?) -> SeatSetting { SeatSetting(mode, ((level ?? 0) + 3) % 4) }

    public func level(of mode: SeatMode) -> Int { self.mode == mode ? level : 0 }

    /// The requests that get a seat here. The car takes heating and ventilation separately, so the other one goes off first.
    public func requests(for seat: Seat, running: Set<SeatMode>) -> [Command] {
        let ending = SeatMode.allCases.filter { $0 != mode && running.contains($0) }.map { Command.seat(seat, $0, 0) }
        return ending + (mode.map { [Command.seat(seat, $0, level)] } ?? [])
    }
}

public extension Command {
    static func seat(_ seat: Seat, _ mode: SeatMode, _ level: Int) -> Command {
        let driver = seat == .driver ? level : nil, passenger = seat == .passenger ? level : nil
        return mode == .heat ? .seatHeat(driver: driver, passenger: passenger) : .seatVent(driver: driver, passenger: passenger)
    }
}

public extension ServiceState {
    /// Nil when the car has not said.
    func seatLevel(_ seat: Seat, _ mode: SeatMode) -> Int? {
        let levels = mode == .heat ? comfort?.seatHeat : comfort?.seatVent
        return seat == .driver ? levels?.driver : levels?.passenger
    }

    func supports(_ seat: Seat, _ mode: SeatMode) -> Bool {
        switch (seat, mode) {
        case (.driver, .heat): supports(.seatHeatDriver)
        case (.driver, .vent): supports(.seatVentDriver)
        case (.passenger, .heat): supports(.seatHeatPassenger)
        case (.passenger, .vent): supports(.seatVentPassenger)
        }
    }

    func confirms(_ setting: SeatSetting, for seat: Seat) -> Bool {
        SeatMode.allCases.allSatisfy { (seatLevel(seat, $0) ?? 0) == setting.level(of: $0) }
    }
}
