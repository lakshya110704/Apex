import Foundation
import SwiftData

/// Everything you have logged, as one JSON file to keep somewhere safe. Keys, sign-ins and meal photos
/// are left out.
struct DataExport: Codable {
    struct Profile: Codable {
        var name: String
        var xp: Int
        var calorieTarget: Int
        var proteinTarget: Int
    }
    struct Exercise: Codable {
        var name: String
        var muscle: String
        var sets: Int
        var reps: Int
        var weightKg: Double
        var log: SetLog?
        var notes: String
    }
    struct Workout: Codable {
        var date: Date
        var type: String
        var minutes: Int
        var heartRate: Int
        var calories: Int
        var notes: String
        var tennis: TennisDetails?
        var planKey: String?
        var exercises: [Exercise]
    }
    struct Meal: Codable {
        var date: Date
        var type: String
        var description: String
        var calories: Int
        var protein: Double
        var carbs: Double
        var fat: Double
    }
    struct Plan: Codable {
        var date: Date
        var text: String
        var done: [String]
    }
    struct CheckIn: Codable {
        var date: Date
        var energy: Int
        var sleepScore: Int
        var focus: [String]
        var note: String
    }
    struct Evening: Codable {
        var date: Date
        var mood: Int
        var accomplishments: String
        var tomorrow: String
    }
    struct Memory: Codable {
        var kind: String
        var text: String
        var created: Date
    }
    struct Message: Codable {
        var date: Date
        var role: String
        var text: String
    }
    struct Scheduled: Codable {
        var weekday: Int
        var type: String
        var enabled: Bool
        var startMinutes: Int?
    }
    struct Review: Codable {
        var weekStart: Date
        var text: String
    }
    struct Focus: Codable {
        var date: Date
        var project: String
        var minutes: Int
    }

    var exportedAt: Date
    var profile: Profile?
    var workouts: [Workout]
    var meals: [Meal]
    var weighIns: [String: Double]
    var plans: [Plan]
    var morningCheckIns: [CheckIn]
    var eveningCheckIns: [Evening]
    var coachMemory: [Memory]
    var coachChat: [Message]
    var schedule: [Scheduled]
    var planChanges: PlanChanges
    var weeklyReviews: [Review]
    var focusSessions: [Focus]

    @MainActor
    static func make(context: ModelContext, defaults: UserDefaults = .standard, now: Date = Date()) throws -> DataExport {
        func all<T: PersistentModel>(_ type: T.Type) throws -> [T] { try context.fetch(FetchDescriptor<T>()) }
        return DataExport(
            exportedAt: now,
            profile: try all(UserProfile.self).first.map {
                Profile(name: $0.name, xp: $0.xpPoints, calorieTarget: $0.customCalorieTarget,
                        proteinTarget: $0.customProteinTarget)
            },
            workouts: try all(WorkoutSession.self).sorted { $0.date < $1.date }.map { w in
                Workout(date: w.date, type: w.type.rawValue, minutes: w.durationMinutes, heartRate: w.averageHeartRate,
                        calories: w.caloriesBurned, notes: w.notes, tennis: w.tennisDetails, planKey: w.planKey,
                        exercises: w.gymExercises.sorted { $0.order < $1.order }.map {
                            Exercise(name: $0.name, muscle: $0.muscleGroup.rawValue, sets: $0.sets, reps: $0.reps,
                                     weightKg: $0.weightKg, log: $0.setLog, notes: $0.notes)
                        })
            },
            meals: try all(MealEntry.self).sorted { $0.date < $1.date }.map {
                Meal(date: $0.date, type: $0.mealType.rawValue, description: $0.mealDescription,
                     calories: $0.estimatedCalories, protein: $0.proteinGrams, carbs: $0.carbsGrams, fat: $0.fatGrams)
            },
            weighIns: WeighInStore.load(defaults),
            plans: try all(DailyPlan.self).sorted { $0.date < $1.date }.map {
                Plan(date: $0.date, text: $0.planText, done: $0.doneKeys)
            },
            morningCheckIns: try all(MorningCheckIn.self).sorted { $0.date < $1.date }.map {
                CheckIn(date: $0.date, energy: $0.energyLevel, sleepScore: $0.sleepScore,
                        focus: $0.focusProjectNames, note: $0.customFocusNote)
            },
            eveningCheckIns: try all(EveningCheckIn.self).sorted { $0.date < $1.date }.map {
                Evening(date: $0.date, mood: $0.moodRating, accomplishments: $0.accomplishments,
                        tomorrow: $0.tomorrowPriority)
            },
            coachMemory: try all(CoachMemory.self).sorted { $0.createdAt < $1.createdAt }.map {
                Memory(kind: $0.kindRaw, text: $0.text, created: $0.createdAt)
            },
            coachChat: try all(CoachMessageRecord.self).sorted { $0.timestamp < $1.timestamp }.map {
                Message(date: $0.timestamp, role: $0.roleRaw, text: $0.content)
            },
            schedule: try all(WorkoutScheduleEntry.self).sorted { $0.dayOfWeek < $1.dayOfWeek }.map {
                Scheduled(weekday: $0.dayOfWeek, type: $0.workoutTypeRaw, enabled: $0.isEnabled,
                          startMinutes: $0.startMinutes)
            },
            planChanges: PlanChanges.load(defaults),
            weeklyReviews: try all(WeeklyReview.self).sorted { $0.weekStart < $1.weekStart }.map {
                Review(weekStart: $0.weekStart, text: $0.text)
            },
            focusSessions: try all(FocusSession.self).sorted { $0.date < $1.date }.map {
                Focus(date: $0.date, project: $0.projectName, minutes: $0.durationMinutes)
            })
    }

    var json: Data {
        get throws {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(self)
        }
    }

    /// Writes the file to the temporary folder, ready to share.
    func write() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Apex-backup-\(TrainingPlan.dayString(exportedAt)).json")
        try json.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}
