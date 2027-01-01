import Foundation

/// The training plan's rules for the next weight, worked out from what was logged. Done in code,
/// so the same history always gives the same answer.
enum Progression {
    static let defaultStepKg = 2.5

    struct Past: Equatable {
        var date: Date
        var log: SetLog
    }

    struct Suggestion: Equatable {
        var weightKg: Double
        var reason: String
    }

    /// On an assisted machine the weight is help, so progress means less of it.
    static func isAssisted(_ name: String) -> Bool { name.lowercased().contains("assisted") }

    /// Every time the exercise was done, newest first. `workouts` must be newest first.
    static func history(for name: String, in workouts: [WorkoutSession]) -> [Past] {
        let wanted = name.lowercased()
        return workouts.flatMap { workout in
            workout.gymExercises
                .filter { $0.name.lowercased() == wanted }
                .map { Past(date: workout.date, log: $0.setLog ?? summaryLog($0)) }
        }
    }

    /// Exercises logged as one line count as that many identical sets.
    private static func summaryLog(_ exercise: GymExercise) -> SetLog {
        let weight = exercise.weightKg > 0 ? exercise.weightKg : nil
        return SetLog(kind: .reps, perHand: false, perSide: false,
                      sets: Array(repeating: SetLog.Item(reps: exercise.reps, weightKg: weight),
                                  count: max(exercise.sets, 1)))
    }

    /// Every rep hit: one step up. Reps missed: back to the previous weight. Sets left out: the same
    /// weight again. Nil when no weight has been logged yet. `reps` covers logs with no target.
    static func next(history: [Past], reps: Int, stepKg: Double, assisted: Bool = false) -> Suggestion? {
        guard let index = history.firstIndex(where: { $0.log.workingKg != nil }),
              let weight = history[index].log.workingKg else { return nil }
        let log = history[index].log
        let target = log.targetReps ?? reps
        let missed = log.sets.filter { $0.reps < target }

        if !missed.isEmpty && assisted {
            let failed = missed.compactMap(\.weightKg).filter { $0 > 0 }.min() ?? weight
            let earlier = history.dropFirst(index + 1).lazy.compactMap(\.log.workingKg).first { $0 > failed }
            let sameDay = log.sets.compactMap(\.weightKg).filter { $0 > failed }.min()
            guard let back = earlier ?? sameDay else {
                return Suggestion(weightKg: failed, reason: "Same help: reps were missed last time")
            }
            return Suggestion(weightKg: back, reason: "Back to \(SetLog.format(back)) kg of help: reps were missed last time")
        }
        if !missed.isEmpty {
            let failed = missed.compactMap(\.weightKg).max() ?? weight
            let earlier = history.dropFirst(index + 1).lazy.compactMap(\.log.workingKg).first { $0 < failed }
            let sameDay = log.sets.compactMap(\.weightKg).filter { $0 > 0 && $0 < failed }.max()
            guard let back = earlier ?? sameDay else {
                return Suggestion(weightKg: failed, reason: "Same weight: reps were missed last time")
            }
            return Suggestion(weightKg: back, reason: "Back to \(SetLog.format(back)) kg: reps were missed last time")
        }
        if log.sets.count < (log.targetSets ?? log.sets.count) {
            return Suggestion(weightKg: weight, reason: "Same weight: not every set was done last time")
        }
        if assisted {
            // A logged 0 would be read as no weight at all, so the help stops one step above it.
            guard weight > stepKg else {
                return Suggestion(weightKg: weight, reason: "Same help: every rep hit, try one without help")
            }
            return Suggestion(weightKg: weight - stepKg,
                              reason: "\(SetLog.format(stepKg)) kg less help: every rep hit last time")
        }
        return Suggestion(weightKg: weight + stepKg,
                          reason: "Up \(SetLog.format(stepKg)) kg: every rep hit last time")
    }
}
