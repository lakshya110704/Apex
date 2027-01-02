import Foundation
import SwiftData

/// Puts the training plan's targets and past sessions into the app once, and its weekly schedule
/// whenever that changes, so later changes you make in Apex are never overwritten.
enum TrainingSetup {
    private static let targetsKey  = "apex_training_targets_applied"
    private static let scheduleKey = "apex_training_schedule_applied"
    private static let scheduleItemsKey = "apex_training_schedule_items"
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

    /// Puts the plan's days into the weekly schedule, and again whenever the plan's days change.
    /// A day you or the coach have changed or removed is left as it is.
    private static func applySchedule(_ plan: TrainingPlan, context: ModelContext, defaults: UserDefaults, now: Date) {
        guard let items = plan.schedule else { return }
        let applied = defaults.data(forKey: scheduleItemsKey)
            .flatMap { try? JSONDecoder().decode([TrainingPlan.ScheduleItem].self, from: $0) }
        guard items != applied else { return }
        let existing = (try? context.fetch(FetchDescriptor<WorkoutScheduleEntry>())) ?? []
        func entry(_ item: TrainingPlan.ScheduleItem) -> WorkoutScheduleEntry? {
            existing.first { $0.dayOfWeek == item.weekday && $0.workoutTypeRaw == item.type }
        }
        func start(_ item: TrainingPlan.ScheduleItem) -> Date? { item.startsOn.flatMap { TrainingPlan.date($0) } }
        func isAsApplied(_ entry: WorkoutScheduleEntry, _ old: TrainingPlan.ScheduleItem) -> Bool {
            // Without a start date in the plan, the entry got the day it was added.
            entry.isEnabled && !entry.addedByCoach && entry.startMinutes == old.minutes
                && (old.startsOn == nil || entry.startsOn == start(old))
        }
        func add(_ item: TrainingPlan.ScheduleItem) {
            guard let type = WorkoutType(rawValue: item.type), entry(item) == nil else { return }
            context.insert(WorkoutScheduleEntry(dayOfWeek: item.weekday, workoutType: type, startMinutes: item.minutes,
                                                startsOn: start(item) ?? now))
        }

        if let applied {
            for item in items {
                guard let old = applied.first(where: { $0.weekday == item.weekday && $0.type == item.type }) else {
                    add(item)
                    continue
                }
                guard old != item, let found = entry(item), isAsApplied(found, old) else { continue }
                found.startMinutes = item.minutes
                if old.startsOn != item.startsOn { found.startsOn = start(item) ?? now }
            }
            for old in applied where !items.contains(where: { $0.weekday == old.weekday && $0.type == old.type }) {
                if let found = entry(old), isAsApplied(found, old) { context.delete(found) }
            }
        } else if defaults.bool(forKey: scheduleKey) {
            // Applied by a version that kept no copy of the days. Only an earlier start and a missing time
            // are safe to carry over.
            for item in items {
                guard let found = entry(item), found.isEnabled, !found.addedByCoach else { continue }
                if found.startMinutes == nil { found.startMinutes = item.minutes }
                if let new = start(item), let current = found.startsOn, current > new { found.startsOn = new }
            }
        } else {
            items.forEach(add)
        }
        defaults.set(true, forKey: scheduleKey)
        defaults.set(try? JSONEncoder().encode(items), forKey: scheduleItemsKey)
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
}
