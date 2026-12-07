import XCTest
@testable import Apex

final class PlanParserTests: XCTestCase {

    private func summary(_ text: String) -> [String] {
        PlanParser.blocks(from: text).map { "\($0.time) \($0.category) \($0.activity)" }
    }

    func testPipeLines() {
        let text = """
        Here is your day:
        7:00 | morning | Wake up and stretch
        - 12:30 | Nutrition | High protein lunch
        18:00 | workout/evening | Tennis drills
        not a plan line
        """
        XCTAssertEqual(summary(text), [
            "07:00 morning Wake up and stretch",
            "12:30 nutrition High protein lunch",
            "18:00 workout Tennis drills",
        ])
    }

    func testJSONArrayFencedOrWrapped() {
        let array = #"[{"time":"08:00","category":"focus","activity":"Deep work"},{"time":"21:00","category":"evening","activity":"Read"}]"#
        let expected = ["08:00 focus Deep work", "21:00 evening Read"]
        XCTAssertEqual(summary(array), expected)
        XCTAssertEqual(summary("```json\n\(array)\n```"), expected)
        XCTAssertEqual(summary("Sure! \(array) Have a good day."), expected)
        XCTAssertEqual(summary(#"{"plan":\#(array)}"#), expected)
    }

    func testJSONWithPipeCategoryIsNotReadAsPipeLines() {
        // Models sometimes echo the schema's "morning|workout|..." on a single line.
        let text = #"[{"time":"07:00","category":"morning|workout","activity":"Run"}]"#
        XCTAssertEqual(summary(text), ["07:00 morning Run"])
    }

    func testItemsWithoutTimeOrActivityAreDropped() {
        let text = #"[{"time":"07:00","activity":""},{"category":"focus","activity":"No time"},{"time":"09:00","activity":"Kept"}]"#
        XCTAssertEqual(summary(text), ["09:00 morning Kept"])
        XCTAssertTrue(PlanParser.blocks(from: "Rest today, no plan.").isEmpty)
        XCTAssertTrue(PlanParser.blocks(from: "").isEmpty)
    }

    func testCleanTime() {
        XCTAssertEqual(PlanParser.cleanTime("07:30"), "07:30")
        XCTAssertEqual(PlanParser.cleanTime("7:30"), "07:30")
        XCTAssertEqual(PlanParser.cleanTime("08:00-09:00"), "08:00")
        XCTAssertEqual(PlanParser.cleanTime("08:00 – 09:00"), "08:00")
        XCTAssertEqual(PlanParser.cleanTime("8:00 AM"), "08:00")
        XCTAssertEqual(PlanParser.cleanTime("8:00 PM"), "20:00", "afternoon times keep their order in the plan")
        XCTAssertEqual(PlanParser.cleanTime("6 p.m."), "18:00")
        XCTAssertEqual(PlanParser.cleanTime("12:15 am"), "00:15")
        XCTAssertEqual(PlanParser.cleanTime("12:30 PM"), "12:30")
        XCTAssertEqual(PlanParser.cleanTime("noon"), "noon")
    }

    func testCleanCategory() {
        XCTAssertEqual(PlanParser.cleanCategory("Workout"), "workout")
        XCTAssertEqual(PlanParser.cleanCategory("rest, evening"), "evening")
        XCTAssertEqual(PlanParser.cleanCategory("snack"), "morning")
    }

    func testDateOfWeekdayIsInTheMondayWeek() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        cal.firstWeekday = 1  // a Sunday-first locale must still get Monday weeks
        let f = ISO8601DateFormatter()
        let sunday = f.date(from: "2026-12-06T10:00:00Z")!
        let wednesday = f.date(from: "2026-12-09T10:00:00Z")!
        for now in [sunday, wednesday] {
            XCTAssertEqual(f.string(from: WeeklyReviewEngine.date(ofWeekday: 2, inWeekOf: now, calendar: cal)),
                           now == sunday ? "2026-11-30T00:00:00Z" : "2026-12-07T00:00:00Z")
        }
        XCTAssertEqual(f.string(from: WeeklyReviewEngine.date(ofWeekday: 1, inWeekOf: wednesday, calendar: cal)), "2026-12-13T00:00:00Z")
        XCTAssertEqual(f.string(from: WeeklyReviewEngine.date(ofWeekday: 7, inWeekOf: wednesday, calendar: cal)), "2026-12-12T00:00:00Z")
    }
}
