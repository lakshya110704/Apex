import XCTest
@testable import Apex

final class LiftProgressTests: XCTestCase {

    private func workout(_ day: String, _ name: String, _ sets: [(Int, Double?)],
                         kind: TrainingPlan.Kind = .reps, perHand: Bool = false) -> WorkoutSession {
        let session = WorkoutSession(date: TrainingPlan.date(day)!, type: .gym)
        let log = SetLog(kind: kind, perHand: perHand, perSide: false,
                         sets: sets.map { SetLog.Item(reps: $0.0, weightKg: $0.1) })
        session.gymExercises = [GymExercise.logged(name: name, muscle: .chest, log: log, order: 0)]
        return session
    }

    func testPointsRunOldestFirstWithOnePerDay() throws {
        let lift = try XCTUnwrap(LiftProgress.lifts(in: [
            workout("2030-03-08", "Press", [(10, 22.5)]),
            workout("2030-03-01", "press", [(10, 20)]),
            workout("2030-03-01", "Press", [(8, 25)]),
        ]).first)
        XCTAssertEqual(lift.name, "Press")
        XCTAssertEqual(lift.points.map(\.topKg), [25, 22.5])
        XCTAssertEqual(lift.points[0].log.sets.count, 2)
    }

    func testRecordsAndNewBest() throws {
        let lift = try XCTUnwrap(LiftProgress.lifts(in: [
            workout("2030-03-01", "Press", [(10, 20), (10, 20)], perHand: true),
            workout("2030-03-08", "Press", [(6, 25)], perHand: true),
        ]).first)
        XCTAssertTrue(lift.isNewBest)
        XCTAssertEqual(lift.records.map(\.value), ["25 kg each hand × 6", "30 kg each hand", "800 kg"])
        XCTAssertEqual(lift.records.last?.date, lift.points[0].date)
    }

    func testRepeatingABestIsNotNewAndKeepsTheFirstDate() throws {
        let lift = try XCTUnwrap(LiftProgress.lifts(in: [
            workout("2030-03-01", "Press", [(10, 20)]),
            workout("2030-03-08", "Press", [(10, 20)]),
        ]).first)
        XCTAssertFalse(lift.isNewBest)
        XCTAssertEqual(lift.records.first?.date, lift.points[0].date)
    }

    func testBodyweightCountsTheBestSet() throws {
        let lift = try XCTUnwrap(LiftProgress.lifts(in: [
            workout("2030-03-01", "Plank", [(30, nil)], kind: .seconds),
            workout("2030-03-08", "Plank", [(40, nil), (35, nil)], kind: .seconds),
        ]).first)
        XCTAssertFalse(lift.isWeighted)
        XCTAssertTrue(lift.isNewBest)
        XCTAssertEqual(lift.records.map(\.value), ["40 sec"])
    }

    @MainActor
    func testCoachGetsRecentDaysNewestFirstAndTheBest() {
        let history = ["2030-03-01", "2030-03-08", "2030-03-15", "2030-03-22"].enumerated().map {
            workout($0.element, "Press", [(10, 20 + Double($0.offset) * 2.5)])
        }
        let lines = LiftProgress.coachLines(history)
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasPrefix("Press: "))
        XCTAssertTrue(lines[0].contains("at 27.5 kg"))
        XCTAssertFalse(lines[0].contains("at 20 kg"), "only the last three days")
        XCTAssertTrue(lines[0].contains("Heaviest: 27.5 kg × 10"))

        var context = ApexContext()
        context.liftLines = lines
        XCTAssertTrue(ClaudeService().buildContextMessage(context).contains(lines[0]))
    }

    func testLessHelpIsBetterOnAnAssistedMachine() throws {
        let lift = try XCTUnwrap(LiftProgress.lifts(in: [
            workout("2030-03-01", "Assisted pull-up", [(8, 30)]),
            workout("2030-03-08", "Assisted pull-up", [(8, 25)]),
        ]).first)
        XCTAssertTrue(lift.isNewBest)
        XCTAssertEqual(lift.records.map(\.value), ["25 kg"])
    }
}
