import Foundation
import Testing
@testable import DeepalKit

@Suite struct HealthTests {
    @Test func oilServiceCountsDownToTheNextMilestone() throws {
        let s = try #require(OilService(odometerKm: 9337.3))
        #expect(s.dueKm == 10_000 && s.followingKm == 15_000)
        guard case let .left(km) = s.status else { Issue.record("not left"); return }
        #expect(Format.tenths(km) == "662.7")
        #expect(Format.tenths(9337.3) == "9,337.3")
        #expect(OilService(odometerKm: 0)?.dueKm == 5_000)
    }

    @Test func oilServiceBoundary() {
        func at(_ km: Double, done: Double? = nil) -> OilService? { OilService(odometerKm: km, completedKm: done) }
        #expect(at(10_000)?.status == .due)
        #expect(at(10_000)?.dueKm == 10_000)
        #expect(at(9_999.999_999)?.status == .due)
        #expect(at(10_000.000_001)?.status == .due)
        #expect(at(9_999.9)?.dueKm == 10_000)
        #expect(at(9_999.9)?.status != .due)
        // Past the milestone with no record: the next one, and never "overdue".
        #expect(at(10_000.1)?.dueKm == 15_000)
        // Recorded as done.
        #expect(at(10_000, done: 10_000)?.dueKm == 15_000)
        #expect(at(9_900, done: 10_000)?.dueKm == 15_000)
        // Known to be outstanding.
        #expect(at(10_250, done: 5_000)?.status == .overdue(250))
        #expect(at(10_250, done: 5_000)?.dueKm == 10_000)
    }

    @Test func oilServiceNeedsAReading() {
        #expect(OilService(odometerKm: nil) == nil)
        #expect(OilService(odometerKm: .nan) == nil)
        #expect(OilService(odometerKm: -1) == nil)
    }

    @Test func oilReminderComesOncePerMilestone() throws {
        func at(_ km: Double?, from previous: Double? = nil, sent: [OilReminder] = []) -> OilReminder? {
            OilReminder(odometerKm: km, previousKm: previous, sent: sent, now: Date(timeIntervalSince1970: 1_000))
        }
        #expect(at(nil) == nil)
        #expect(at(4_799.9, from: 4_790) == nil)
        let first = try #require(at(4_800, from: 4_790))
        #expect(first.dueKm == 5_000)
        #expect(first.event == ServiceEvent(t: 1_000, id: "oil_service", title: "Oil change in 200 km",
                                            body: "Due at 5,000 km. The car has done 4,800 km."))
        // Not again before the milestone, on it, or just after it.
        for km in [4_801, 4_950, 5_000, 5_010.0] { #expect(at(km, from: 4_800, sent: [first]) == nil) }
        #expect(at(9_800, from: 9_790, sent: [first])?.dueKm == 10_000)
        #expect(at(5_000)?.event.title == "Oil change due")
        // A long drive without a reading in the last 200 km still counts, a jump that no drive explains does not.
        #expect(at(5_120, from: 4_750)?.dueKm == 5_000)
        #expect(at(5_120, from: 4_750)?.event.title == "Oil change due")
        #expect(at(9_337, from: 0) == nil)
        #expect(at(5_120, from: 5_100) == nil)
        #expect(at(5_120) == nil)
    }

    @Test func chargingAlertsAreReworded() {
        func text(_ id: String, _ title: String, _ body: String?) -> AlertText { AlertText(.init(t: 0, id: id, title: title, body: body)) }
        let started = text("charge_started", "Charging started", "35% · about 3 h 1 min to full")
        #expect(started.title == "Charging started at 35%")
        #expect(started.short == "About 3 h 1 min to full")
        #expect(started.full == "Estimated time to full: 3 h 1 min")
        let bare = text("charge_started", "Charging resumed", "35%")
        #expect(bare.title == "Charging resumed at 35%" && bare.full == nil)
        #expect(text("charge_started", "Charging started", "null%").title == "Charging started")

        let stopped = text("charge_interrupted", "Charging stopped at 82%", "Still plugged in. The power may have cut out.")
        #expect(stopped.title == "Charging stopped at 82%" && stopped.short == "Still plugged in")
        #expect(stopped.full == "Still plugged in.\nPower may have been interrupted.")
        // Nothing is claimed that the alert does not say.
        #expect(text("charge_interrupted", "Charging stopped at null%", nil) == text("charge_interrupted", "Charging stopped", nil))
        #expect(text("charge_interrupted", "Charging stopped", nil).full == nil)
        // Other alerts pass through.
        let other = text("tire_pressure", "Front left tire pressure", "28 psi.")
        #expect(other.title == "Front left tire pressure" && other.full == "28 psi.")
    }

    @Test func alertsGroupByLocalDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Karachi"))
        func at(_ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
        }
        func event(_ date: Date) -> ServiceEvent { .init(t: Int(date.timeIntervalSince1970), id: "x", title: "x") }
        // 00:05 and 23:55 are ten minutes apart, and the same day in UTC.
        let late = event(try at(24, 23, 55)), early = event(try at(25, 0, 5)), noon = event(try at(25, 12, 0)), old = event(try at(21, 7, 22))
        let days = ServiceEvent.byDay([old, early, noon, late, noon], calendar: calendar)
        #expect(days.map(\.events) == [[noon, early], [late], [old]])

        let now = try at(25, 17, 0)
        #expect(days.map { Format.dayHeading($0.day, now: now, calendar: calendar) } == ["Today, 25 Dec", "Yesterday, 24 Dec", "Mon, 21 Dec"])
        // The same alerts after midnight.
        #expect(Format.dayHeading(days[0].day, now: try at(26, 0, 1), calendar: calendar) == "Yesterday, 25 Dec")
        let nextYear = try #require(calendar.date(byAdding: .month, value: 1, to: now))
        #expect(Format.dayHeading(days[0].day, now: nextYear, calendar: calendar) == "Fri, 25 Dec 2026")
    }
}
