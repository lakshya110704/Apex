import XCTest
import SwiftData
@testable import Apex

@MainActor
final class DataExportTests: XCTestCase {

    func testHoldsWhatWasLoggedAndNoKeys() throws {
        let container = try ModelContainer(
            for: UserProfile.self, WorkoutSession.self, GymExercise.self, MealEntry.self, DailyPlan.self,
            MorningCheckIn.self, EveningCheckIn.self, CoachMemory.self, CoachMessageRecord.self,
            WorkoutScheduleEntry.self, WeeklyReview.self, FocusSession.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        context.insert(UserProfile(name: "Sam", claudeAPIKey: "not-for-the-file"))
        let session = WorkoutSession(date: TrainingPlan.date("2030-03-01")!, type: .gym)
        context.insert(session)
        let log = SetLog(kind: .reps, perHand: false, perSide: false, sets: [SetLog.Item(reps: 10, weightKg: 20)])
        session.gymExercises = [GymExercise.logged(name: "Press", muscle: .chest, log: log, order: 0)]
        context.insert(MealEntry(mealDescription: "Toast", estimatedCalories: 200))

        let name = "DataExportTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(WeighInStore.encode(["2030-03-01": 80]), forKey: WeighInStore.key)

        let export = try DataExport.make(context: context, defaults: defaults)
        let data = try export.json
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("not-for-the-file"))

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(DataExport.self, from: data)
        XCTAssertEqual(back.workouts.first?.exercises.first?.log, log)
        XCTAssertEqual(back.meals.map(\.description), ["Toast"])
        XCTAssertEqual(back.weighIns, ["2030-03-01": 80])
    }
}
