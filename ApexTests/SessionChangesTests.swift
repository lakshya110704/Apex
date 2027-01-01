import XCTest
import SwiftData
@testable import Apex

/// Moves, skips, tournament week, Watch matching and the streak, on a made-up programme.
final class SessionChangesTests: XCTestCase {

    private let changesPlan = """
    {"version": 1, "templates": [{"id": "a", "name": "Day A", "exercises": [
        {"name": "Press", "muscle": "Chest", "sets": 3, "reps": 10},
        {"name": "Goblet squat", "muscle": "Legs", "sets": 2, "reps": 10},
        {"name": "Intervals", "muscle": "Cardio", "kind": "rounds", "sets": 1, "reps": 8}]},
      {"id": "legs", "name": "Legs", "exercises": [{"name": "Leg press", "muscle": "Legs", "sets": 3, "reps": 10}]}],
     "days": [], "weekly": {"from": "2030-03-01", "days": {"tue": "a", "fri": "legs"}}}
    """

    private func plan() throws -> TrainingPlan { try TrainingPlan.decode(Data(changesPlan.utf8)) }
    private func day(_ string: String) -> Date { TrainingPlan.date(string)! }

    func testAMovedSessionKeepsItsKey() throws {
        var changes = PlanChanges()
        changes.move("2030-03-05", to: "2030-03-06")
        XCTAssertNil(try plan().session(on: day("2030-03-05"), changes: changes))
        XCTAssertEqual(try plan().session(on: day("2030-03-06"), changes: changes)?.key, "2030-03-05/a")
        XCTAssertEqual(changes.adjust([], on: day("2030-03-06"), plan: try plan()), [.gym])
        XCTAssertEqual(changes.adjust([.gym, .tennis], on: day("2030-03-05"), plan: try plan()), [.tennis])
        changes.move("2030-03-05", to: "2030-03-05")
        XCTAssertEqual(changes, PlanChanges())
    }

    func testASkippedSessionIsNotPlanned() throws {
        var changes = PlanChanges()
        changes.setSkipped(true, "2030-03-05", .gym)
        changes.setSkipped(true, "2030-03-05", .tennis)
        XCTAssertNil(try plan().session(on: day("2030-03-05"), changes: changes))
        XCTAssertEqual(changes.adjust([.gym, .tennis], on: day("2030-03-05"), plan: try plan()), [])
        XCTAssertEqual(try plan().nextSession(after: day("2030-03-04"), changes: changes)?.key, "2030-03-08/legs")
        XCTAssertEqual(PlanChanges.decode(changes.data), changes)
    }

    func testTournamentWeekHalvesSetsAndDropsIntervals() throws {
        var changes = PlanChanges()
        changes.tournament = "2030-03-10"   // a Sunday
        let session = try XCTUnwrap(plan().session(on: day("2030-03-05"), changes: changes))
        XCTAssertEqual(session.exercises.map(\.name), ["Press", "Goblet squat"])
        XCTAssertEqual(session.exercises.map(\.sets), [2, 1])
        XCTAssertEqual(try plan().session(on: day("2030-03-12"), changes: changes)?.exercises.count, 3)
    }

    func testNoLegWorkInTheTwoDaysBeforeMatches() throws {
        var changes = PlanChanges()
        changes.tournament = "2030-03-09"
        XCTAssertNil(try plan().session(on: day("2030-03-08"), changes: changes), "a leg day with nothing left")
        XCTAssertEqual(changes.adjust([.gym], on: day("2030-03-08"), plan: try plan()), [])
        XCTAssertEqual(try plan().session(on: day("2030-03-05"), changes: changes)?.exercises.count, 2,
                       "four days before, legs stay")
    }

    func testStreakKeepsRestDaysAndEndsOnAMissedOne() {
        let planned: Set<Date> = [day("2030-03-05"), day("2030-03-07")].reduce(into: []) {
            $0.insert(Calendar.current.startOfDay(for: $1))
        }
        func count(_ dates: [String], now: String, scheduled: Bool = true) -> Int {
            WorkoutStreak.count(workoutDates: dates.map(day), hasSchedule: scheduled,
                                isPlanned: { planned.contains($0) }, now: day(now))
        }
        XCTAssertEqual(count(["2030-03-05", "2030-03-07"], now: "2030-03-09"), 2)
        XCTAssertEqual(count(["2030-03-04", "2030-03-07"], now: "2030-03-07"), 1, "the 5th was missed")
        XCTAssertEqual(count(["2030-03-05"], now: "2030-03-07"), 1, "today is not over")
        XCTAssertEqual(count(["2030-03-05", "2030-03-05"], now: "2030-03-05"), 1)
        XCTAssertEqual(count(["2030-03-01"], now: "2030-03-04", scheduled: true), 1)
        XCTAssertEqual(count(["2030-03-01"], now: "2030-03-05", scheduled: false), 0, "three days off")
    }

    @MainActor
    func testWatchWorkoutJoinsTheLoggedSession() throws {
        let container = try ModelContainer(for: WorkoutSession.self, GymExercise.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let logged = WorkoutSession(date: day("2030-03-05"), type: .gym, notes: "Day A", xpEarned: 50)
        let bare = WorkoutSession(date: day("2030-03-05"), type: .gym, averageHeartRate: 120, xpEarned: 50,
                                  importedFromHealthKit: true, healthKitUUID: "w1")
        context.insert(logged)
        context.insert(bare)
        let watch = [WatchMatching.Watch(uuid: "w1", type: .gym, start: day("2030-03-05"), minutes: 42, calories: 300),
                     WatchMatching.Watch(uuid: "w2", type: .tennis, start: day("2030-03-05"), minutes: 60),
                     WatchMatching.Watch(uuid: "w3", type: .gym, start: day("2030-03-06"), minutes: 30)]
        let matches = WatchMatching.matches(watch: watch, sessions: [logged, bare])
        XCTAssertEqual(matches.map(\.watch.uuid), ["w1"])
        XCTAssertEqual(WatchMatching.apply(try XCTUnwrap(matches.first), in: context), 50)
        try context.save()
        let left = try context.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(left.count, 1)
        XCTAssertEqual(left.first?.healthKitUUID, "w1")
        XCTAssertEqual(left.first?.durationMinutes, 42)
        XCTAssertEqual(left.first?.averageHeartRate, 120)
        XCTAssertTrue(WatchMatching.matches(watch: watch, sessions: left).isEmpty)
    }
}
