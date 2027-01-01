import Foundation
import SwiftData

/// One set as it is being logged.
struct SetEntry: Codable, Equatable {
    /// Reps, seconds, rounds or minutes, depending on the exercise's kind.
    var reps: Int
    /// Per dumbbell when the exercise is per hand. Nil for bodyweight, or until it is filled in.
    var weightKg: Double?
    var done = false
}

struct DraftExercise: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var muscle: MuscleGroup
    var kind: TrainingPlan.Kind
    var perHand: Bool
    var perSide: Bool
    var bodyweight: Bool
    var stepKg: Double
    var target: String?
    var sets: [SetEntry]

    var takesWeight: Bool { !bodyweight && (kind == .reps || kind == .seconds) }
}

/// A session in progress. It is saved on every change, so closing the app loses nothing,
/// and it counts for nothing (history, streak, XP) until it is finished.
struct WorkoutDraft: Codable, Equatable {
    var planKey: String
    var name: String
    var note: String?
    var startedAt: Date
    var updatedAt: Date
    var exercises: [DraftExercise]

    var doneSets: Int { exercises.reduce(0) { $0 + $1.sets.filter(\.done).count } }
    var totalSets: Int { exercises.reduce(0) { $0 + $1.sets.count } }

    /// Fills in a planned session. A weight the plan fixes for the date comes first, then what was
    /// lifted last time (`lastWeights`, by lowercased name), then the plan's starting weight.
    static func start(_ session: TrainingPlan.Session, lastWeights: [String: Double] = [:], now: Date = Date()) -> WorkoutDraft {
        let exercises = session.exercises.map { planned -> DraftExercise in
            let kind = planned.kind ?? .reps
            let bodyweight = planned.bodyweight ?? false
            var exercise = DraftExercise(
                name: planned.name,
                muscle: MuscleGroup(rawValue: planned.muscle) ?? .fullBody,
                kind: kind,
                perHand: planned.perHand ?? false,
                perSide: planned.perSide ?? false,
                bodyweight: bodyweight,
                stepKg: planned.stepKg ?? 2.5,
                target: planned.target,
                sets: [])
            let weight = exercise.takesWeight
                ? session.datedWeights[planned.name] ?? lastWeights[planned.name.lowercased()] ?? planned.weightKg
                : nil
            exercise.sets = Array(repeating: SetEntry(reps: planned.reps, weightKg: weight), count: max(planned.sets, 1))
            return exercise
        }
        return WorkoutDraft(planKey: session.key, name: session.name, note: session.note,
                            startedAt: now, updatedAt: now, exercises: exercises)
    }

    /// Changes a set's weight, and the weight of the sets after it that are not done yet.
    mutating func setWeight(_ weight: Double?, exercise e: Int, set s: Int) {
        guard exercises.indices.contains(e), exercises[e].sets.indices.contains(s) else { return }
        let value = weight.map { max($0, 0) }
        exercises[e].sets[s].weightKg = value
        for later in (s + 1)..<exercises[e].sets.count where !exercises[e].sets[later].done {
            exercises[e].sets[later].weightKg = value
        }
    }

    mutating func addSet(exercise e: Int) {
        guard exercises.indices.contains(e), var copy = exercises[e].sets.last else { return }
        copy.done = false
        exercises[e].sets.append(copy)
    }

    mutating func removeSet(exercise e: Int) {
        guard exercises.indices.contains(e), exercises[e].sets.count > 1 else { return }
        exercises[e].sets.removeLast()
    }

    /// Minutes from start to the last change, so a session finished hours later is not counted as long.
    var durationMinutes: Int {
        min(max(Int(updatedAt.timeIntervalSince(startedAt) / 60), 1), 240)
    }

    /// Saves the ticked sets as a workout. Exercises with nothing ticked are left out.
    func makeSession(in context: ModelContext) -> WorkoutSession? {
        let logged = exercises.compactMap { exercise -> (DraftExercise, [SetEntry])? in
            let done = exercise.sets.filter(\.done)
            return done.isEmpty ? nil : (exercise, done)
        }
        guard !logged.isEmpty else { return nil }
        let session = WorkoutSession(date: startedAt, type: .gym, durationMinutes: durationMinutes, notes: name)
        session.planKey = planKey
        context.insert(session)
        session.gymExercises = logged.enumerated().map { index, item in
            let (exercise, done) = item
            let log = SetLog(kind: exercise.kind, perHand: exercise.perHand, perSide: exercise.perSide,
                             sets: done.map { SetLog.Item(reps: $0.reps, weightKg: $0.weightKg) })
            let gym = GymExercise.logged(name: exercise.name, muscle: exercise.muscle, log: log, order: index)
            context.insert(gym)
            return gym
        }
        return session
    }
}

/// The draft lives in UserDefaults: small, written on every tap, and outside the workout history.
enum WorkoutDraftStore {
    private static let key = "apex_workout_draft"

    static func load(_ defaults: UserDefaults = .standard) -> WorkoutDraft? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WorkoutDraft.self, from: $0) }
    }

    static func save(_ draft: WorkoutDraft, _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(draft) { defaults.set(data, forKey: key) }
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
