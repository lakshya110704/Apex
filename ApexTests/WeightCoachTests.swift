import SwiftData
import XCTest
@testable import Apex

/// Every name and number here is made up.
final class WeightCoachTests: XCTestCase {

    private let row = TrainingPlan.Exercise(name: "Row", muscle: "Back", sets: 3, reps: 10)

    private func past(_ sets: [(Int, Double?)], day: String = "2030-03-05", effort: SetLog.Effort? = nil) -> Progression.Past {
        Progression.Past(date: TrainingPlan.date(day)!,
                         log: SetLog(kind: .reps, perHand: false, perSide: false,
                                     sets: sets.map { SetLog.Item(reps: $0.0, weightKg: $0.1) },
                                     targetReps: 10, targetSets: 3, effort: effort))
    }

    private func hit(_ kg: Double = 20, effort: SetLog.Effort? = nil) -> Progression.Past {
        past([(10, kg), (10, kg), (10, kg)], effort: effort)
    }

    private func lift(_ history: [Progression.Past]) throws -> WeightCoach.Lift {
        try XCTUnwrap(WeightCoach.lift(row, past: history))
    }

    func testGoingUpHasToBeEarned() throws {
        XCTAssertEqual(try lift([hit()]).choices, [15, 17.5, 20, 22.5])
        XCTAssertEqual(try lift([past([(10, 20), (9, 20), (8, 20)]), hit(17.5)]).choices, [15, 17.5, 20], "missed reps")
        XCTAssertEqual(try lift([past([(10, 20), (10, 20)])]).choices, [15, 17.5, 20], "sets left out")
        XCTAssertEqual(try lift([hit(2.5)]).choices, [2.5, 5], "never zero or less")
    }

    func testFirstWeightsAreLeftToYou() {
        XCTAssertNil(WeightCoach.lift(row, past: []))
        XCTAssertNil(WeightCoach.lift(row, past: [past([(10, nil)])]))
    }

    func testFixedBodyweightAndCardioAreLeftOut() {
        let dips = TrainingPlan.Exercise(name: "Dips", muscle: "Chest", sets: 3, reps: 8, bodyweight: true)
        let bike = TrainingPlan.Exercise(name: "Bike", muscle: "Cardio", kind: .rounds, sets: 1, reps: 8)
        let session = TrainingPlan.Session(key: "k", date: Date(), templateID: "a", name: "A", note: nil,
                                           exercises: [row, dips, bike], datedWeights: ["Row": 30])
        XCTAssertTrue(WeightCoach.lifts(for: session, history: []).isEmpty)
    }

    func testReadsAnAnswerWithTextAroundIt() throws {
        let lift = try lift([hit()])
        let reply = "```json\n{\"lifts\":[{\"n\":1,\"kg\":22.5,\"why\":\"All 10s and\\n it felt easy\"}]}\n```"
        let pick = try XCTUnwrap(WeightCoach.parse(reply, lifts: [lift])["Row"])
        XCTAssertEqual(pick.weightKg, 22.5)
        XCTAssertEqual(pick.reason, "All 10s and it felt easy")
    }

    func testBadAnswersAreIgnored() throws {
        let lifts = [try lift([hit()])]
        for reply in ["", "Go heavy!", "{\"lifts\":[",
                      #"{"lifts":[{"n":1,"kg":40,"why":"Big jump"}]}"#,
                      #"{"lifts":[{"n":1,"kg":21,"why":"Not offered"}]}"#,
                      #"{"lifts":[{"n":2,"kg":20,"why":"No such lift"}]}"#,
                      #"{"lifts":[{"n":1,"kg":20}]}"#,
                      #"{"lifts":[{"n":1,"kg":20,"why":"a"},{"n":1,"kg":22.5,"why":"b"}]}"#] {
            XCTAssertTrue(WeightCoach.parse(reply, lifts: lifts).isEmpty, reply)
        }
    }

    func testOneBadLiftDoesNotSpoilTheOthers() throws {
        var press = try lift([hit(10)])
        press.name = "Press"
        let reply = #"{"lifts":[{"n":1,"kg":99,"why":"x"},{"n":2,"kg":10,"why":"Hold, it was hard"}]}"#
        XCTAssertEqual(WeightCoach.parse(reply, lifts: [try lift([hit()]), press]).keys.sorted(), ["Press"])
    }

    func testRulesStandInWhenThereIsNoCurrentPick() throws {
        let now = try lift([hit()])
        let picks = WeightCoach.Picks(sessionKey: "k", byExercise: [
            "Row": WeightCoach.Pick(weightKg: 20, reason: "Short sleep", basis: now.basis)])

        XCTAssertEqual(WeightCoach.decide(now, picks: picks, sessionKey: "k"),
                       Progression.Suggestion(weightKg: 20, reason: "AI: Short sleep"))
        XCTAssertFalse(WeightCoach.needsPicks([now], picks: picks, sessionKey: "k"))

        XCTAssertEqual(WeightCoach.decide(now, picks: nil, sessionKey: "k").weightKg, 22.5)
        XCTAssertEqual(WeightCoach.decide(now, picks: picks, sessionKey: "other").weightKg, 22.5)

        let edited = try lift([past([(10, 20), (10, 20), (7, 20)]), hit(17.5)])
        XCTAssertEqual(WeightCoach.decide(edited, picks: picks, sessionKey: "k").weightKg, 17.5)
        XCTAssertTrue(WeightCoach.needsPicks([edited], picks: picks, sessionKey: "k"))
    }

    func testDataHasWhatTheCoachNeeds() throws {
        let day = TrainingPlan.date("2030-03-12")!
        let session = TrainingPlan.Session(key: "k", date: day, templateID: "a", name: "Upper", note: nil,
                                           exercises: [row], datedWeights: [:])
        let text = WeightCoach.dataBlock(
            session: session, lifts: [try lift([hit(effort: .hard)])], rules: ["Keep 2 reps left"],
            memories: [.init(kind: .note, text: "Sore elbow"),
                       .init(kind: .note, text: "Old cold", validUntil: TrainingPlan.date("2030-03-01"))],
            body: .init(weightKg: 70, sleepHours: 5.5, averageSleep: 7.5),
            tennis: [.init(date: TrainingPlan.date("2030-03-11")!, minutes: 90, isMatch: true)],
            upcoming: ["tomorrow tennis"])
        for expected in ["LIFT 1: Row, today 3 x 10 reps", "7 days ago: 10, 10, 10 reps at 20 kg, target 3 x 10, felt hard",
                         "Choose from: 15, 17.5, 20, 22.5", "slept 5.5 h (7-day average 7.5)", "yesterday match 90 min",
                         "tomorrow tennis", "Sore elbow", "Keep 2 reps left"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
        XCTAssertFalse(text.contains("Old cold"))
        XCTAssertFalse(text.contains("HRV"), "unknown numbers are left out")
    }

    func testOlderLogsWithNoEffortStillOpen() throws {
        let old = #"{"kind":"reps","perHand":false,"perSide":false,"sets":[{"reps":10,"weightKg":20}]}"#
        XCTAssertNil(try JSONDecoder().decode(SetLog.self, from: Data(old.utf8)).effort)
    }

    func testClaudePicksTheWeightsOnceItIsSetUp() {
        XCTAssertEqual(AIProvider.forWeights(selected: .gemini, claudeReady: true), .anthropic)
        XCTAssertEqual(AIProvider.forWeights(selected: .gemini, claudeReady: false), .gemini)
        XCTAssertEqual(AIProvider.anthropic.weightsModel, "claude-opus-5-6")
    }

    func testANewNoteOrEnergyAsksAgain() throws {
        let lifts = [try lift([hit()])]
        let day = TrainingPlan.date("2030-03-12")!
        func situation(_ energy: Int, _ notes: [String]) -> String {
            WeightCoach.situation(energy: energy, memories: notes.map { .init(kind: .note, text: $0) }, tournament: nil, on: day)
        }
        let picks = WeightCoach.Picks(sessionKey: "k", byExercise: [
            "Row": .init(weightKg: 20, reason: "Hold", basis: lifts[0].basis)], situation: situation(3, []))
        XCTAssertFalse(WeightCoach.needsPicks(lifts, picks: picks, sessionKey: "k", situation: situation(3, [])))
        XCTAssertTrue(WeightCoach.needsPicks(lifts, picks: picks, sessionKey: "k", situation: situation(3, ["Sore shoulder"])))
        XCTAssertTrue(WeightCoach.needsPicks(lifts, picks: picks, sessionKey: "k", situation: situation(1, [])))
        XCTAssertFalse(WeightCoach.needsPicks([], picks: nil, sessionKey: "k"), "nothing to choose")
    }

    func testStartUsesThePickAndKeepsTheEffort() throws {
        let session = TrainingPlan.Session(key: "k", date: Date(), templateID: "a", name: "A", note: nil,
                                           exercises: [row], datedWeights: [:])
        let container = try ModelContainer(for: WorkoutSession.self, GymExercise.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let old = WorkoutSession(type: .gym)
        context.insert(old)
        old.gymExercises = [GymExercise.logged(name: "Row", muscle: .back, log: hit().log, order: 0)]

        let now = try XCTUnwrap(WeightCoach.lifts(for: session, history: [old]).first)
        let picks = WeightCoach.Picks(sessionKey: "k", byExercise: [
            "Row": .init(weightKg: 20, reason: "Match tomorrow", basis: now.basis)])
        var draft = WorkoutDraft.start(session, history: [old], picks: picks)
        XCTAssertEqual(draft.exercises[0].sets[0].weightKg, 20)
        XCTAssertEqual(draft.exercises[0].weightReason, "AI: Match tomorrow")
        XCTAssertEqual(WorkoutDraft.start(session, history: [old]).exercises[0].sets[0].weightKg, 22.5)

        draft.exercises[0].sets[0].done = true
        draft.exercises[0].effort = .hard
        let saved = try XCTUnwrap(draft.makeSession(in: context))
        XCTAssertEqual(saved.gymExercises.first?.setLog?.effort, .hard)
    }
}
