import Foundation
import Testing

@testable import AUNCoreBridge

struct IslamicFixtureTests {
    /// Every day of the fixture's months, against the system's Umm al-Qura calendar.
    @Test func theHijriTableIsUmmAlQura() throws {
        var hijri = Calendar(identifier: .islamicUmmAlQura)
        hijri.timeZone = .gmt
        let start = try #require(hijri.date(from: DateComponents(year: 1448, month: 4, day: 1, hour: 12)))
        for offset in 0..<149 {
            let date = start.addingTimeInterval(Double(offset) * 86400)
            let expected = hijri.dateComponents([.year, .month, .day], from: date)
            let actual = try #require(FixtureIslamicService().hijri(on: date))
            #expect(actual.day == expected.day && actual.month == expected.month && actual.year == expected.year)
        }
    }
}
