import Foundation

/// A charging schedule as the owner edits it. Times are minutes after midnight in the schedule's own time zone.
public struct ChargeWindow: Equatable, Sendable {
    public var start = 23 * 60
    public var end = 6 * 60
    public var hasEnd = true
    public var everyDay = true
    /// 1 is Monday, 7 is Sunday. A day is the one the window starts on.
    public var days: Set<Int> = []

    public enum Problem: Equatable, Sendable { case tooShort, noDays }

    public init() {}

    /// The saved values of an active schedule. Nil when there is none or its start cannot be read.
    public init?(_ plan: ServiceState.ChargeSchedule?) {
        guard let plan, plan.enabled == true, let start = Self.minutes(plan.start) else { return nil }
        self.start = start
        if let end = Self.minutes(plan.end) { self.end = end } else { hasEnd = false }
        let days = Set(plan.days ?? []).intersection(1...7)
        if !days.isEmpty, days.count < 7 {
            everyDay = false
            self.days = days
        }
    }

    public var endsNextDay: Bool { hasEnd && end < start }
    public var duration: Int? { hasEnd ? (end - start + 1440) % 1440 : nil }

    /// "7 hours overnight".
    public var summary: String? {
        duration.map { Format.spokenDuration(minutes: $0) + (endsNextDay ? " overnight" : "") }
    }

    public var problem: Problem? {
        // The maker's own app refuses an S05 window under 30 minutes.
        if let duration, duration < 30 { return .tooShort }
        return !everyDay && days.isEmpty ? .noDays : nil
    }

    /// Picking all seven days is the same schedule as every day.
    public var sentDays: [Int]? { everyDay || days.count == 7 ? nil : days.sorted() }

    public func command(revision: String, timeZone: String) -> Command {
        .chargeSchedule(enabled: true, start: Self.clock(start), end: hasEnd ? Self.clock(end) : nil,
                        timeZone: timeZone, revision: revision, days: sentDays)
    }

    static func clock(_ minutes: Int) -> String { String(format: "%02d%02d", minutes / 60, minutes % 60) }

    static func minutes(_ clock: String?) -> Int? {
        guard let clock, clock.count == 4, let value = Int(clock), (0..<24).contains(value / 100), (0..<60).contains(value % 100) else { return nil }
        return value / 100 * 60 + value % 100
    }
}
