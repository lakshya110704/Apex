import XCTest
@testable import Apex

final class WeightCheckTests: XCTestCase {

    private let now = TrainingPlan.date("2030-03-29")!

    private func readings(_ values: [(String, Double)]) -> [WeightCheck.Reading] {
        values.map { WeightCheck.Reading(day: "2030-03-\($0.0)", kg: $0.1) }
    }

    func testFlatWeightOverThreeWeeksSuggestsACut() throws {
        let stall = try XCTUnwrap(WeightCheck.stall(readings([("08", 80), ("15", 80.2), ("22", 79.9), ("29", 79.8)]),
                                                    target: 2200, now: now))
        XCTAssertEqual(stall.newCalories, 2050)
        XCTAssertEqual(stall.weeks, 3)
    }

    func testLosingWeightSuggestsNothing() {
        XCTAssertNil(WeightCheck.stall(readings([("08", 81), ("15", 80.5), ("22", 80), ("29", 79.5)]),
                                       target: 2200, now: now))
    }

    func testNeedsTwoWeeksOfRecentWeighIns() {
        XCTAssertNil(WeightCheck.stall(readings([("22", 80), ("29", 80)]), target: 2200, now: now), "one week")
        XCTAssertNil(WeightCheck.stall(readings([("01", 80), ("15", 80)]), target: 2200, now: now), "out of date")
    }

    func testStartsAgainAfterYouAnswer() {
        let flat = readings([("08", 80), ("15", 80), ("22", 80), ("29", 80)])
        XCTAssertNil(WeightCheck.stall(flat, target: 2200, answered: TrainingPlan.date("2030-03-22"), now: now))
    }

    func testNeverGoesBelowTheFloor() {
        let flat = readings([("08", 80), ("29", 80)])
        XCTAssertNil(WeightCheck.stall(flat, target: 1900, now: now))
        XCTAssertNil(WeightCheck.stall(flat, target: 0, now: now))
    }

    func testTypedWeighInWinsOverHealth() {
        let merged = WeightCheck.merge(health: readings([("01", 80), ("08", 81)]), typed: ["2030-03-08": 79])
        XCTAssertEqual(merged.map(\.kg), [80, 79])
    }
}
