import XCTest
@testable import Apex

final class SleepScheduleTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// January 2027: the 1st is a Friday.
    private func day(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: 9))!
    }

    func testWeekendTimesCoverFridayNightToSundayMorning() {
        let s = SleepSchedule(weekdayWake: 360, weekdayBed: 1320, weekendWake: 540, weekendBed: 30)
        XCTAssertEqual(s.wake(on: day(1), calendar: calendar), 360)
        XCTAssertEqual(s.bedtime(on: day(1), calendar: calendar), 30)
        XCTAssertEqual(s.wake(on: day(3), calendar: calendar), 540)
        XCTAssertEqual(s.bedtime(on: day(3), calendar: calendar), 1320)
    }

    func testHoursCrossMidnight() {
        XCTAssertEqual(SleepSchedule.hours(bed: 1380, wake: 420), 8)
        XCTAssertEqual(SleepSchedule.hours(bed: 30, wake: 420), 6.5)
    }

    func testHealthWinsAndTypedSleepOnlyCountsThatDay() {
        var setup = SleepSetup()
        setup.typedDay = day(4)
        setup.typedHours = 5
        XCTAssertEqual(setup.sleptHours(health: 7.2, on: day(4), calendar: calendar), 7.2)
        XCTAssertEqual(setup.sleptHours(health: 0, on: day(4), calendar: calendar), 5)
        XCTAssertEqual(setup.sleptHours(health: 0, on: day(5), calendar: calendar), 0)
    }

    func testPlanLinesInventNothing() {
        XCTAssertEqual(SleepSetup().planLines(sleptHours: 0, on: day(4), calendar: calendar), [])
        var setup = SleepSetup()
        setup.schedule = SleepSchedule()
        XCTAssertEqual(setup.planLines(sleptHours: 8, on: day(4), calendar: calendar), ["Sleep: wake 07:00, in bed by 23:00"])
        XCTAssertEqual(setup.planLines(sleptHours: 5, on: day(4), calendar: calendar).count, 2)
    }

    func testSetupIsAskedOnceAndGoalsAreCheckedMonthly() {
        var setup = SleepSetup()
        XCTAssertTrue(setup.needsSetup)
        XCTAssertFalse(setup.goalsCheckDue(now: day(4), calendar: calendar))
        setup.skipped = true
        XCTAssertFalse(setup.needsSetup)
        setup.goalsConfirmedAt = day(1)
        XCTAssertFalse(setup.goalsCheckDue(now: day(30), calendar: calendar))
        XCTAssertTrue(setup.goalsCheckDue(now: day(31), calendar: calendar))
        XCTAssertEqual(SleepSetup.decode(setup.encoded), setup)
    }

    func testOverlappingSleepFromTwoSourcesCountsOnce() {
        let start = day(4)
        func span(_ from: Double, _ to: Double) -> DateInterval {
            DateInterval(start: start.addingTimeInterval(from * 3600), end: start.addingTimeInterval(to * 3600))
        }
        XCTAssertEqual(HealthKitService.asleepSeconds([span(0, 4), span(1, 5), span(6, 7), span(6, 7)]), 6 * 3600)
        XCTAssertEqual(HealthKitService.asleepSeconds([]), 0)
    }
}
