import Foundation
import Testing
@testable import DeepalKit

@Suite struct SeatTests {
    @Test func tapsCycleFromHighToOff() {
        var seen: [Int] = []
        var level: Int?
        for _ in 0..<5 {
            let next = SeatSetting.tapping(.heat, at: level)
            level = next.level(of: .heat)
            seen.append(next.level)
        }
        #expect(seen == [3, 2, 1, 0, 3])
        #expect(SeatSetting.tapping(.vent, at: 1) == .off)
    }

    @Test func switchingModeEndsTheOtherFirst() {
        let heat = SeatSetting.tapping(.heat, at: 0)
        #expect(heat.requests(for: .driver, running: [.vent]) == [.seatVent(driver: 0, passenger: nil), .seatHeat(driver: 3, passenger: nil)])
        #expect(heat.requests(for: .passenger, running: [.heat]) == [.seatHeat(driver: nil, passenger: 3)])
        #expect(SeatSetting.off.requests(for: .passenger, running: [.vent]) == [.seatVent(driver: nil, passenger: 0)])
        #expect(SeatSetting.off.requests(for: .driver, running: []).isEmpty)
    }

    @Test func onlyAMatchingReportConfirms() throws {
        let json = #"{"comfort":{"seatHeat":{"driver":2,"passenger":0},"seatVent":{"driver":0,"passenger":3}}}"#
        let state = try JSONDecoder().decode(ServiceState.self, from: Data(json.utf8))
        #expect(state.confirms(SeatSetting(.heat, 2), for: .driver))
        #expect(!state.confirms(SeatSetting(.heat, 3), for: .driver))
        #expect(state.confirms(SeatSetting(.vent, 3), for: .passenger))
        #expect(!state.confirms(.off, for: .passenger))
    }
}
