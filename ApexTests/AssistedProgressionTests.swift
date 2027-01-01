import XCTest
@testable import Apex

final class AssistedProgressionTests: XCTestCase {

    private func past(_ kg: Double, reps: [Int] = [8, 8, 8], day: String = "2030-03-08") -> Progression.Past {
        Progression.Past(date: TrainingPlan.date(day)!,
                         log: SetLog(kind: .reps, perHand: false, perSide: false,
                                     sets: reps.map { SetLog.Item(reps: $0, weightKg: kg) }, targetReps: 8, targetSets: 3))
    }

    private func next(_ history: [Progression.Past]) -> Double? {
        Progression.next(history: history, reps: 8, stepKg: 2.5, assisted: true)?.weightKg
    }

    func testEveryRepHitMeansLessHelp() {
        XCTAssertEqual(next([past(30)]), 27.5)
        XCTAssertEqual(next([past(2.5)]), 2.5, "never logs zero")
    }

    func testMissedRepsGoBackToThePreviousHelp() {
        XCTAssertEqual(next([past(25, reps: [8, 7, 6]), past(30, day: "2030-03-01")]), 30)
        XCTAssertEqual(next([past(25, reps: [8, 7, 6])]), 25)
    }

    func testTheAIMayOnlyMakeItHarderByWhatTheRulesAllow() throws {
        let planned = TrainingPlan.Exercise(name: "Assisted pull-up", muscle: "Back", sets: 3, reps: 8)
        XCTAssertEqual(try XCTUnwrap(WeightCoach.lift(planned, past: [past(30)])).choices, [27.5, 30, 32.5, 35])
        XCTAssertEqual(try XCTUnwrap(WeightCoach.lift(planned, past: [past(30, reps: [8, 6, 6])])).choices, [30, 32.5, 35])
    }
}
