import Foundation
import SwiftData

/// Puts the training plan's targets, weekly schedule and past sessions into the app, each once,
/// so later changes you make in Apex are never overwritten by the next launch.
enum TrainingSetup {
    private static let targetsKey  = "apex_training_targets_applied"
    private static let scheduleKey = "apex_training_schedule_applied"
    private static let historyKey  = "apex_training_history_applied"

    @MainActor
    static func applyIfNeeded(_ plan: TrainingPlan, profile: UserProfile, context: ModelContext,
                              defaults: UserDefaults = .standard, now: Date = Date()) {
        applyTargets(plan, profile: profile, defaults: defaults)
        applySchedule(plan, context: context, defaults: defaults, now: now)
        applyHistory(plan, context: context, defaults: defaults)
        try? context.save()
    }

    private static func applyTargets(_ plan: TrainingPlan, profile: UserProfile, defaults: UserDefaults) {
        guard let targets = plan.targets, !defaults.bool(forKey: targetsKey) else { return }
        if let calories = targets.calories { profile.customCalorieTarget = calories }
        if let protein = targets.protein { profile.customProteinTarget = protein }
        defaults.set(true, forKey: targetsKey)
    }

    /// Adds the plan's days to the weekly schedule. Days already there are left as they are.
    private static func applySchedule(_ plan: TrainingPlan, context: ModelContext, defaults: UserDefaults, now: Date) {
        guard let items = plan.schedule, !defaults.bool(forKey: scheduleKey) else { return }
        let existing = (try? context.fetch(FetchDescriptor<WorkoutScheduleEntry>())) ?? []
        for item in items {
            guard let type = WorkoutType(rawValue: item.type),
                  !existing.contains(where: { $0.dayOfWeek == item.weekday && $0.workoutType == type }) else { continue }
            context.insert(WorkoutScheduleEntry(dayOfWeek: item.weekday, workoutType: type, startMinutes: item.minutes,
                                                startsOn: item.startsOn.flatMap { TrainingPlan.date($0) } ?? now))
        }
        defaults.set(true, forKey: scheduleKey)
    }

    /// Past sessions go in as history: no XP and no streak, since they were not logged on the day.
    private static func applyHistory(_ plan: TrainingPlan, context: ModelContext, defaults: UserDefaults) {
        var applied = Set(defaults.stringArray(forKey: historyKey) ?? [])
        for past in plan.history ?? [] where !applied.contains(past.id) {
            guard let date = TrainingPlan.date(past.date) else { continue }
            let session = WorkoutSession(date: date, type: .gym, notes: past.name)
            session.planKey = "history/\(past.id)"
            context.insert(session)
            session.gymExercises = past.exercises.enumerated().map { index, e in
                let log = SetLog(kind: e.kind ?? .reps, perHand: e.perHand ?? false, perSide: e.perSide ?? false,
                                 sets: Array(repeating: SetLog.Item(reps: e.reps, weightKg: e.weightKg),
                                             count: max(e.sets, 1)))
                let exercise = GymExercise.logged(name: e.name, muscle: MuscleGroup(rawValue: e.muscle) ?? .fullBody,
                                                  log: log, order: index)
                context.insert(exercise)
                return exercise
            }
            applied.insert(past.id)
        }
        defaults.set(Array(applied), forKey: historyKey)
    }

    /// The weight last used for each exercise, by lowercased name. `workouts` must be newest first.
    static func lastWeights(from workouts: [WorkoutSession]) -> [String: Double] {
        var weights: [String: Double] = [:]
        for workout in workouts {
            for exercise in workout.gymExercises where exercise.weightKg > 0 {
                let name = exercise.name.lowercased()
                if weights[name] == nil { weights[name] = exercise.weightKg }
            }
        }
        return weights
    }
}
