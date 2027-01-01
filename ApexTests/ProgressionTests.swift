import XCTest
import SwiftData
@testable import Apex

final class ProgressionTests: XCTestCase {

    private func past(_ sets: [(Int, Double?)], reps: Int? = 10, count: Int? = 3) -> Progression.Past {
        Progression.Past(date: TrainingPlan.date("2030-03-01")!,
                         log: SetLog(kind: .reps, perHand: false, perSide: false,
                                     sets: sets.map { SetLog.Item(reps: $0.0, weightKg: $0.1) },
                                     targetReps: reps, targetSets: count))
    }

    private func next(_ history: [Progression.Past]) -> Double? {
        Progression.next(history: history, reps: 10, stepKg: 2.5)?.weightKg
    }

    func testEveryRepHitGoesUpOneStep() {
        XCTAssertEqual(next([past([(10, 20), (10, 20), (11, 20)])]), 22.5)
    }

    func testMissedRepsGoBackToThePreviousWeight() {
        let missed = past([(10, 22.5), (9, 22.5), (8, 22.5)])
        XCTAssertEqual(next([missed, past([(10, 20), (10, 20), (10, 20)])]), 20)
        XCTAssertEqual(next([missed]), 22.5, "nothing to go back to")
        XCTAssertEqual(next([past([(8, 22.5), (10, 20), (10, 20)])]), 20, "dropped during the session")
    }

    func testSetsLeftOutRepeatTheWeight() {
        XCTAssertEqual(next([past([(10, 20), (10, 20)])]), 20)
    }

    func testOlderLogsUseThePlansReps() {
        XCTAssertEqual(next([past([(10, 20)], reps: nil, count: nil)]), 22.5)
        XCTAssertNil(next([past([(10, nil)], reps: nil, count: nil)]), "no weight yet")
        XCTAssertNil(next([]))
    }

    func testIntervalClock() {
        let clock = IntervalClock(rounds: 2, hardSeconds: 30, easySeconds: 60)
        XCTAssertEqual(clock.state(after: 0), .init(round: 1, phase: .hard, secondsLeft: 30, completed: 0))
        XCTAssertEqual(clock.state(after: 30), .init(round: 1, phase: .easy, secondsLeft: 60, completed: 1))
        XCTAssertEqual(clock.state(after: 95), .init(round: 2, phase: .hard, secondsLeft: 25, completed: 1))
        XCTAssertEqual(clock.state(after: 180), .init(round: 2, phase: .finished, secondsLeft: 0, completed: 2))
    }

    func testRoundsRampWeeklyUpToTheCap() throws {
        let json = """
        {"version": 1,
         "templates": [{"id": "a", "name": "A", "exercises": [
           {"name": "Bike", "muscle": "Cardio", "kind": "rounds", "sets": 1, "reps": 8,
            "ramp": {"from": "2030-03-12", "addPerWeek": 1, "max": 12}}]}],
         "days": [{"date": "2030-03-05", "template": "a", "reps": {"Bike": 4}}],
         "weekly": {"from": "2030-03-11", "days": {"tue": "a"}}}
        """
        let plan = try TrainingPlan.decode(Data(json.utf8))
        func rounds(_ day: String) -> Int? { plan.session(on: TrainingPlan.date(day)!)?.exercises[0].reps }
        XCTAssertEqual(rounds("2030-03-05"), 4)
        XCTAssertEqual(rounds("2030-03-12"), 8)
        XCTAssertEqual(rounds("2030-03-19"), 9)
        XCTAssertEqual(rounds("2030-06-04"), 12)
    }

    @MainActor
    func testEditingASetUpdatesTheSummaryAndTheNextWeight() throws {
        let container = try ModelContainer(for: WorkoutSession.self, GymExercise.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let session = WorkoutSession(type: .gym)
        container.mainContext.insert(session)
        let exercise = GymExercise.logged(name: "Row", muscle: .back, log: past([(10, 20), (10, 20), (10, 20)]).log, order: 0)
        session.gymExercises = [exercise]

        var log = try XCTUnwrap(exercise.setLog)
        log.sets[2] = SetLog.Item(reps: 7, weightKg: 25)
        exercise.update(log: log)

        XCTAssertEqual(exercise.weightKg, 25)
        XCTAssertEqual(exercise.sets, 3)
        XCTAssertEqual(next(Progression.history(for: "row", in: [session])), 20)
    }
}
