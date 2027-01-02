import XCTest
import SwiftData
@testable import Apex

/// A made-up programme. The real one is private and never in the repository.
let samplePlanJSON = """
{
  "version": 1,
  "templates": [
    {"id": "a", "name": "Day A", "exercises": [
      {"name": "Press", "muscle": "Chest", "sets": 3, "reps": 10, "weightKg": 20, "perHand": true},
      {"name": "Plank", "muscle": "Core", "kind": "seconds", "sets": 3, "reps": 30, "bodyweight": true},
      {"name": "Intervals", "muscle": "Cardio", "kind": "rounds", "sets": 1, "reps": 8, "bodyweight": true},
      {"name": "Curl", "muscle": "Biceps", "sets": 2, "reps": 12}
    ]}
  ],
  "days": [
    {"date": "2030-03-05", "template": "a", "sets": 2, "weights": {"Press": 22.5}, "reps": {"Intervals": 4}},
    {"date": "2030-03-06", "note": "Rest"},
    {"date": "2030-03-12", "note": "Holiday"}
  ],
  "weekly": {"from": "2030-03-11", "days": {"tue": "a"}},
  "schedule": [
    {"weekday": 3, "type": "Gym"},
    {"weekday": 7, "type": "Gym", "startsOn": "2030-03-16"}
  ],
  "targets": {"calories": 2000, "protein": 120},
  "history": [
    {"id": "h1", "date": "2030-03-01", "name": "Upper", "exercises": [
      {"name": "Press", "muscle": "Chest", "sets": 2, "reps": 10, "weightKg": 17.5, "perHand": true}
    ]}
  ]
}
"""

final class TrainingPlanTests: XCTestCase {

    private func plan() throws -> TrainingPlan {
        try TrainingPlan.decode(Data(samplePlanJSON.utf8))
    }

    private func day(_ string: String) -> Date { TrainingPlan.date(string)! }

    func testDayLineTellsTheDailyPlanWhatTheTrainingPlanHas() throws {
        let plan = try plan()
        let none = PlanChanges()
        XCTAssertEqual(plan.dayLine(on: day("2030-03-05"), changes: none), "Training plan today: gym session Day A")
        XCTAssertEqual(plan.dayLine(on: day("2030-03-12"), changes: none), "Training plan today: no gym session (Holiday)")
    }

    func testDayLineGivesTheGymTime() throws {
        var plan = try plan()
        plan.schedule = [.init(weekday: 7, type: "Gym", minutes: 1320, startsOn: nil)]
        let line = "Training plan today: gym session Day A at "
        XCTAssertEqual(plan.dayLine(on: day("2030-03-05"), changes: PlanChanges()), line + "22:00",
                       "a day without its own time uses the usual one")
        XCTAssertEqual(plan.dayLine(on: day("2030-03-05"), changes: PlanChanges(), gymAt: 600), line + "10:00")
    }

    func testDatedEntryChangesSetsWeightsAndReps() throws {
        let session = try XCTUnwrap(plan().session(on: day("2030-03-05")))
        XCTAssertEqual(session.key, "2030-03-05/a")
        XCTAssertEqual(session.exercises.map(\.sets), [2, 2, 1, 2], "interval rounds stay one entry")
        XCTAssertEqual(session.exercises[0].weightKg, 22.5)
        XCTAssertEqual(session.exercises[2].reps, 4)
    }

    func testNormalWeekStartsOnItsDateAndDatedDaysWin() throws {
        let plan = try plan()
        XCTAssertNil(plan.session(on: day("2030-02-26")), "a Tuesday before the normal week")
        XCTAssertNil(plan.session(on: day("2030-03-12")), "a dated day off wins over the weekly Tuesday")
        XCTAssertEqual(plan.restNote(on: day("2030-03-12")), "Holiday")
        XCTAssertEqual(plan.session(on: day("2030-03-19"))?.exercises[0].sets, 3)
        XCTAssertEqual(plan.nextSession(after: day("2030-03-06"))?.key, "2030-03-19/a")
    }

    func testDraftWeightOrderIsDatedThenProgressionThenStart() throws {
        let plan = try plan()
        let history = [workout("Press", reps: [10, 10, 10], kg: 27.5)]
        let dated = WorkoutDraft.start(plan.session(on: day("2030-03-05"))!, history: history)
        XCTAssertEqual(dated.exercises[0].sets.map(\.weightKg), [22.5, 22.5])
        let later = WorkoutDraft.start(plan.session(on: day("2030-03-19"))!, history: history)
        XCTAssertEqual(later.exercises[0].sets.first?.weightKg, 30)
        XCTAssertTrue(later.exercises[0].lastTime?.contains("10, 10, 10 reps at 27.5 kg") == true)
        XCTAssertEqual(WorkoutDraft.start(plan.session(on: day("2030-03-19"))!).exercises[0].sets.first?.weightKg, 20)
        XCTAssertNil(later.exercises[1].sets[0].weightKg, "bodyweight")
        XCTAssertNil(later.exercises[3].sets[0].weightKg, "picked on the day")
    }

    private func workout(_ name: String, reps: [Int], kg: Double) -> WorkoutSession {
        let session = WorkoutSession(date: day("2030-03-01"), type: .gym)
        let log = SetLog(kind: .reps, perHand: false, perSide: false,
                         sets: reps.map { SetLog.Item(reps: $0, weightKg: kg) })
        session.gymExercises = [GymExercise.logged(name: name, muscle: .chest, log: log, order: 0)]
        return session
    }

    func testChangingAWeightCarriesToSetsNotYetDone() throws {
        var draft = WorkoutDraft.start(try plan().session(on: day("2030-03-19"))!)
        draft.exercises[0].sets[2].done = true
        draft.setWeight(25, exercise: 0, set: 0)
        XCTAssertEqual(draft.exercises[0].sets.map(\.weightKg), [25, 25, 20])
    }

    func testDraftSurvivesBeingClosed() throws {
        let name = "TrainingPlanTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var draft = WorkoutDraft.start(try plan().session(on: day("2030-03-05"))!)
        draft.exercises[0].sets[0].done = true
        WorkoutDraftStore.save(draft, defaults)
        XCTAssertEqual(WorkoutDraftStore.load(defaults), draft)
        WorkoutDraftStore.clear(defaults)
        XCTAssertNil(WorkoutDraftStore.load(defaults))
    }

    @MainActor
    func testFinishingKeepsOnlyTickedSets() throws {
        let container = try ModelContainer(for: WorkoutSession.self, GymExercise.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        var draft = WorkoutDraft.start(try plan().session(on: day("2030-03-05"))!, now: day("2030-03-05"))
        XCTAssertNil(draft.makeSession(in: container.mainContext), "nothing ticked")

        draft.exercises[0].sets[0].done = true
        draft.exercises[0].sets[1].reps = 8
        draft.exercises[0].sets[1].done = true
        draft.updatedAt = draft.startedAt.addingTimeInterval(40 * 60)
        let session = try XCTUnwrap(draft.makeSession(in: container.mainContext))

        XCTAssertEqual(session.planKey, "2030-03-05/a")
        XCTAssertEqual(session.durationMinutes, 40)
        XCTAssertEqual(session.gymExercises.count, 1)
        let exercise = session.gymExercises[0]
        XCTAssertEqual(exercise.sets, 2)
        XCTAssertEqual(exercise.weightKg, 22.5)
        XCTAssertEqual(exercise.setLog?.sets.map(\.reps), [10, 8])
        XCTAssertEqual(exercise.volumeKg, 18 * 22.5 * 2, "both dumbbells count")
    }
}

@MainActor
final class TrainingSetupTests: XCTestCase {

    func testAppliesOnceAndKeepsLaterEdits() throws {
        let plan = try TrainingPlan.decode(Data(samplePlanJSON.utf8))
        let container = try ModelContainer(for: WorkoutSession.self, GymExercise.self, UserProfile.self,
                                           WorkoutScheduleEntry.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let name = "TrainingSetupTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let profile = UserProfile(name: "")
        context.insert(profile)

        TrainingSetup.applyIfNeeded(plan, profile: profile, context: context, defaults: defaults)
        XCTAssertEqual(profile.customCalorieTarget, 2000)
        XCTAssertEqual(profile.xpPoints, 0, "history earns nothing")
        XCTAssertNil(profile.lastWorkoutDate, "history does not count toward the streak")

        profile.customCalorieTarget = 1900
        TrainingSetup.applyIfNeeded(plan, profile: profile, context: context, defaults: defaults)
        XCTAssertEqual(profile.customCalorieTarget, 1900)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutScheduleEntry>()), 2)
        let lastWeek = Date().addingTimeInterval(-7 * 86_400)
        XCTAssertFalse(try context.fetch(FetchDescriptor<WorkoutScheduleEntry>()).contains { $0.isActive(on: lastWeek) },
                       "days before the plan arrived are not missed sessions")

        let history = try context.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(Progression.history(for: "press", in: history).first?.log.workingKg, 17.5)
    }
}

@MainActor
final class TrainingScheduleUpdateTests: XCTestCase {

    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private var suite = ""
    private var profile: UserProfile!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: WorkoutSession.self, GymExercise.self, UserProfile.self,
                                       WorkoutScheduleEntry.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        suite = "TrainingScheduleUpdateTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        profile = UserProfile(name: "")
        context.insert(profile)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func apply(_ items: [TrainingPlan.ScheduleItem]) throws {
        var plan = try TrainingPlan.decode(Data(samplePlanJSON.utf8))
        plan.schedule = items
        TrainingSetup.applyIfNeeded(plan, profile: profile, context: context, defaults: defaults)
    }

    private func entry(_ weekday: Int) throws -> WorkoutScheduleEntry? {
        try context.fetch(FetchDescriptor<WorkoutScheduleEntry>()).first { $0.dayOfWeek == weekday }
    }

    private func gym(_ weekday: Int, _ startsOn: String? = nil, minutes: Int? = nil) -> TrainingPlan.ScheduleItem {
        .init(weekday: weekday, type: "Gym", minutes: minutes, startsOn: startsOn)
    }

    func testANewPlanMovesAddsAndRemovesUntouchedDays() throws {
        try apply([gym(3), gym(5), gym(7, "2030-03-16")])
        try apply([gym(3, minutes: 1320), gym(6), gym(7, "2030-03-09")])
        XCTAssertEqual(try entry(3)?.startMinutes, 1320)
        XCTAssertNil(try entry(5))
        XCTAssertNotNil(try entry(6))
        XCTAssertEqual(try entry(7)?.startsOn, TrainingPlan.date("2030-03-09"))
    }

    func testANewPlanLeavesYourOwnChanges() throws {
        try apply([gym(3), gym(5), gym(7, "2030-03-16")])
        try entry(3)?.startMinutes = 600
        try entry(7)?.isEnabled = false
        context.delete(try XCTUnwrap(entry(5)))
        try context.save()
        try apply([gym(3, minutes: 1320), gym(5, minutes: 1320), gym(7, "2030-03-09")])
        XCTAssertEqual(try entry(3)?.startMinutes, 600)
        XCTAssertNil(try entry(5), "a day you removed stays removed")
        XCTAssertEqual(try entry(7)?.startsOn, TrainingPlan.date("2030-03-16"))
    }

    func testAnOlderInstallGetsTheEarlierStart() throws {
        defaults.set(true, forKey: "apex_training_schedule_applied")
        context.insert(WorkoutScheduleEntry(dayOfWeek: 7, workoutType: .gym,
                                            startsOn: TrainingPlan.date("2030-03-16")))
        try apply([gym(3), gym(7, "2030-03-09", minutes: 1320)])
        XCTAssertEqual(try entry(7)?.startsOn, TrainingPlan.date("2030-03-09"))
        XCTAssertEqual(try entry(7)?.startMinutes, 1320)
        XCTAssertNil(try entry(3), "a missing day may be one you removed")
    }
}
