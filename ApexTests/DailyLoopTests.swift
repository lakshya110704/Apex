import XCTest
@testable import Apex

@MainActor
final class DailyLoopTests: XCTestCase {

    private func at(day: Int = 10, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
    }

    private func makeDefaults() -> UserDefaults {
        let name = "DailyLoopTests-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    // MARK: Check-ins

    func testDueCheckInByTimeOfDay() {
        XCTAssertNil(DailyLoop.dueCheckIn(morningDone: false, eveningDone: false, now: at(0, 30)))
        XCTAssertEqual(DailyLoop.dueCheckIn(morningDone: false, eveningDone: false, now: at(4)), .morning)
        XCTAssertNil(DailyLoop.dueCheckIn(morningDone: true, eveningDone: false, now: at(18, 59)))
        XCTAssertEqual(DailyLoop.dueCheckIn(morningDone: true, eveningDone: false, now: at(19)), .evening)
        XCTAssertEqual(DailyLoop.dueCheckIn(morningDone: false, eveningDone: false, now: at(20)), .morning)
        XCTAssertNil(DailyLoop.dueCheckIn(morningDone: true, eveningDone: true, now: at(20)))
    }

    func testNeedsRefreshOnANewDayOrWhenOld() {
        XCTAssertFalse(DailyLoop.needsRefresh(last: nil, now: at(8)))
        XCTAssertFalse(DailyLoop.needsRefresh(last: at(8), now: at(8, 14)))
        XCTAssertTrue(DailyLoop.needsRefresh(last: at(8), now: at(8, 15)))
        XCTAssertTrue(DailyLoop.needsRefresh(last: at(23, 55), now: at(day: 11, 0, 1)))
    }

    func testPickedProjectsReachTheCoach() {
        let checkIn = MorningCheckIn.completed(energyLevel: 4, sleepScore: 70, recoveryRating: "High",
                                               motivation: "", focusProjects: ["Apex", "Thesis"])
        XCTAssertTrue(checkIn.isComplete)
        let text = ClaudeService().buildContextMessage(ApexContext(focusProjects: checkIn.focusProjectNames))
        XCTAssertTrue(text.contains("Apex, Thesis"))
    }

    // MARK: Focus timer

    func testFocusTimeCountsWhileTheAppIsAsleep() {
        let timer = FocusTimerService(defaults: makeDefaults())
        timer.start(projectName: "Apex", category: .startup, now: at(9))
        timer.refresh(now: at(9, 45))   // no ticks in between, as when the phone is locked
        XCTAssertEqual(timer.elapsedSeconds, 45 * 60)
        let result = timer.stop(now: at(9, 50))
        XCTAssertEqual(result.minutes, 50)
        XCTAssertEqual(result.start, at(9))
        XCTAssertEqual(result.end, at(9, 50))
        XCTAssertFalse(timer.isRunning)
    }

    func testFocusSessionSurvivesTheAppBeingClosed() {
        let defaults = makeDefaults()
        FocusTimerService(defaults: defaults).start(projectName: "Apex", category: .startup, now: at(9))

        let relaunched = FocusTimerService(defaults: defaults)
        relaunched.restore(now: at(10))
        XCTAssertTrue(relaunched.isRunning)
        XCTAssertEqual(relaunched.currentProjectName, "Apex")
        XCTAssertEqual(relaunched.currentProjectCategory, .startup)
        XCTAssertEqual(relaunched.stop(now: at(10, 30)).minutes, 90)

        let later = FocusTimerService(defaults: defaults)
        later.restore(now: at(11))
        XCTAssertFalse(later.isRunning)
    }

    func testForgottenFocusSessionIsCutOff() {
        let timer = FocusTimerService(defaults: makeDefaults())
        timer.start(projectName: "Apex", category: .startup, now: at(9))
        XCTAssertEqual(timer.stop(now: at(day: 11, 9)).minutes, 8 * 60)
    }

    // MARK: Food logged from chat

    func testMealLineIsReadAndHidden() {
        let reply = "Logged it. 100 g protein left.\n\n[meal snack at 20:15: protein bar and 100 g paneer | ~465 kcal | 45g | 30 | 18]"
        let (text, meals) = CoachMemoryEngine.extractMeals(from: reply, now: at(20, 49))
        XCTAssertEqual(text, "Logged it. 100 g protein left.")
        XCTAssertEqual(meals, [.init(type: .snack, date: at(20, 15), text: "protein bar and 100 g paneer",
                                     calories: 465, protein: 45, carbs: 30, fat: 18)])
    }

    func testMealTimeStillToComeCountsAsNow() {
        let meals = CoachMemoryEngine.extractMeals(from: "[meal dinner at 22:30: dal | 400 | 20]", now: at(20, 49)).meals
        XCTAssertEqual(meals.first?.date, at(20, 49))
        XCTAssertEqual(meals.first?.fat, 0)
    }

    func testUnreadableMealLineStaysVisible() {
        let reply = "Here. [meal snack: a bar]"
        let result = CoachMemoryEngine.extractMeals(from: reply)
        XCTAssertEqual(result.text, reply)
        XCTAssertTrue(result.meals.isEmpty)
    }

    func testChatSeesTimeSessionsAndMeals() {
        let block = CoachMemoryEngine.todayBlock(now: at(20, 49), today: ["Gym at 22:00"], tomorrow: ["Tennis"],
                                                 plan: [], meals: [])
        XCTAssertTrue(block.contains("20:49"))
        XCTAssertTrue(block.contains("Gym at 22:00"))
        XCTAssertTrue(block.contains("Tennis"))
        XCTAssertTrue(block.contains("None yet"))
        XCTAssertTrue(ClaudeService().buildContextMessage(ApexContext(planInfo: block)).contains("Gym at 22:00"))
    }

    func testNoSleepMeansNoRecoveryRating() {
        let text = ClaudeService().buildContextMessage(ApexContext(recoveryRating: "Moderate", sleepScore: 0))
        XCTAssertTrue(text.contains("Sleep score: not reported | Recovery: not reported"))
    }
}
