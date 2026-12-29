import Foundation

/// Where the car stands on the 5,000 km oil change schedule.
public struct OilService: Equatable, Sendable {
    public enum Status: Equatable, Sendable { case left(Double), due, overdue(Double) }

    public static let interval = 5_000.0
    /// The car reports tenths of a kilometre, so anything closer than half a tenth is on the milestone.
    private static let tolerance = 0.05

    public let dueKm: Double
    public let status: Status
    public var followingKm: Double { dueKm + Self.interval }

    /// Nil without a usable odometer reading. `completedKm` is the last milestone known to be done. Without it the
    /// next milestone at or above the reading is used, because mileage alone never proves a service was done or missed.
    public init?(odometerKm: Double?, completedKm: Double? = nil) {
        guard let km = odometerKm, km.isFinite, km >= 0 else { return nil }
        let next = max(1, ((km - Self.tolerance) / Self.interval).rounded(.up)) * Self.interval
        dueKm = completedKm.map { $0 + Self.interval } ?? next
        let remaining = dueKm - km
        status = abs(remaining) < Self.tolerance ? .due : remaining > 0 ? .left(remaining) : .overdue(-remaining)
    }
}

/// The phone's own alert that an oil change is near. Made once for each milestone and kept with the car's alerts.
public struct OilReminder: Codable, Equatable, Sendable {
    public static let distance = 200.0
    /// A longer jump between two readings is not a missed drive but a bad reading or another car.
    private static let longestGap = 1_000.0

    public let dueKm: Double
    public let event: ServiceEvent

    /// Nil unless the car is within 200 km of a milestone, or passed one since the previous reading, that has no
    /// reminder yet.
    public init?(odometerKm: Double?, previousKm: Double?, completedKm: Double? = nil, sent: [OilReminder], now: Date = .now) {
        guard let km = odometerKm, let service = OilService(odometerKm: km, completedKm: completedKm) else { return nil }
        var due = service.dueKm
        if due - km > Self.distance {
            guard let previousKm, km - previousKm <= Self.longestGap,
                  let passed = OilService(odometerKm: previousKm, completedKm: completedKm)?.dueKm, passed < km else { return nil }
            due = passed
        }
        guard !sent.contains(where: { $0.dueKm == due }) else { return nil }
        dueKm = due
        let left = (due - km).rounded()
        event = ServiceEvent(t: Int(now.timeIntervalSince1970), id: "oil_service",
                             title: left >= 1 ? "Oil change in \(Format.groupedKm(left))" : "Oil change due",
                             body: "Due at \(Format.groupedKm(due)). The car has done \(Format.groupedKm(km)).")
    }
}

/// An alert's wording for the screen. The service sends a title and one line of text; charging alerts are reworded
/// from what that text actually says, and everything else passes through unchanged.
public struct AlertText: Equatable, Sendable {
    public let title: String
    public let short: String?
    public let full: String?

    public init(_ event: ServiceEvent) {
        let body = event.body.flatMap { $0.isEmpty ? nil : $0 }
        // The service writes "null%" when the car gave no level.
        var title = event.title.replacingOccurrences(of: " at null%", with: "")
        switch event.id {
        case "charge_started":
            // "35% · about 3 h 1 min to full", where either part can be missing.
            guard let body, let match = body.wholeMatch(of: /(\d+(?:\.\d+)?|null)%(?: · about (.+) to full)?/) else { break }
            if match.1 != "null", let level = Double(match.1) { title += " at " + Format.percent(level) }
            self.title = title
            short = match.2.map { "About \($0) to full" }
            full = match.2.map { "Estimated time to full: \($0)" }
            return
        case "charge_interrupted":
            guard body == "Still plugged in. The power may have cut out." else { break }
            self.title = title
            short = "Still plugged in"
            full = "Still plugged in.\nPower may have been interrupted."
            return
        default: break
        }
        self.title = title
        short = body
        full = body
    }
}

public extension ServiceEvent {
    /// Newest day first, newest alert first within it, by the local calendar.
    static func byDay(_ events: [ServiceEvent], calendar: Calendar = .current) -> [(day: Date, events: [ServiceEvent])] {
        Dictionary(grouping: recentUnique(events)) { calendar.startOfDay(for: $0.date) }
            .map { (day: $0.key, events: $0.value) }
            .sorted { $0.day > $1.day }
    }
}
