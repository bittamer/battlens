import Foundation
import Testing
@testable import battlens

@Test
func durationParserAcceptsSecondsMinutesHoursAndBareSeconds() throws {
    #expect(try DurationParser.parse("90") == 90)
    #expect(try DurationParser.parse("90s") == 90)
    #expect(try DurationParser.parse("2m") == 120)
    #expect(try DurationParser.parse("1.5h") == 5_400)
    #expect(try DurationParser.parse(" 3M ") == 180)
}

@Test
func durationParserRejectsInvalidDurations() {
    for value in ["", "0", "-1m", "abc", "10d"] {
        var didThrow = false

        do {
            _ = try DurationParser.parse(value)
        } catch {
            didThrow = true
        }

        #expect(didThrow)
    }
}
