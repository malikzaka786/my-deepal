import Foundation
import Testing
@testable import DeepalKit

@Suite struct ChargeWindowTests {
    private func plan(_ json: String) throws -> ServiceState.ChargeSchedule {
        try JSONDecoder().decode(ServiceState.ChargeSchedule.self, from: Data(json.utf8))
    }

    @Test func overnightAndDaytimeWindows() {
        var w = ChargeWindow() // 23:00 to 06:00
        #expect(w.endsNextDay && w.duration == 420 && w.summary == "7 hours overnight" && w.problem == nil)
        w.start = 9 * 60; w.end = 10 * 60 + 30
        #expect(!w.endsNextDay && w.summary == "1 hour 30 minutes")
        w.start = 23 * 60 + 45; w.end = 5
        #expect(w.endsNextDay && w.duration == 20 && w.problem == .tooShort)
        w.end = w.start
        #expect(w.problem == .tooShort)
        w.hasEnd = false
        #expect(w.problem == nil && w.summary == nil && !w.endsNextDay)
    }

    @Test func daysNeedAtLeastOne() {
        var w = ChargeWindow()
        w.everyDay = false
        #expect(w.problem == .noDays)
        w.days = [5, 1, 3]
        #expect(w.problem == nil && w.sentDays == [1, 3, 5])
        w.days = Set(1...7)
        #expect(w.sentDays == nil)
        w.days = [1]; w.everyDay = true
        #expect(w.sentDays == nil)
    }

    @Test func savedValuesLoadForEditing() throws {
        let daily = try #require(ChargeWindow(plan(#"{"enabled":true,"start":"2215","end":"0540"}"#)))
        #expect(daily.start == 1335 && daily.end == 340 && daily.hasEnd && daily.everyDay)
        let open = try #require(ChargeWindow(plan(#"{"enabled":true,"start":"0000","days":[1,5]}"#)))
        #expect(open.start == 0 && !open.hasEnd && !open.everyDay && open.days == [1, 5])
        #expect(ChargeWindow(try plan(#"{"enabled":false,"start":"2215"}"#)) == nil)
        #expect(ChargeWindow(try plan(#"{"enabled":true,"start":"2460"}"#)) == nil)
        #expect(ChargeWindow(nil) == nil)
    }

    @Test func commandCarriesTheWindow() throws {
        var w = ChargeWindow()
        func body() throws -> [String: Any] {
            let data = try JSONEncoder().encode(CommandRequest(w.command(revision: "r", timeZone: "GMT+05:00")))
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        #expect(try body()["end"] as? String == "0600")
        #expect(try body()["days"] == nil)
        w.hasEnd = false; w.everyDay = false; w.days = [3, 1]
        #expect(try body()["end"] == nil)
        #expect(try body()["days"] as? [Int] == [1, 3])
        #expect(try body()["timeZone"] as? String == "GMT+05:00")
    }
}
