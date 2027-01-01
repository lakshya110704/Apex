import Foundation

/// Each exercise over time, and the best it has been, worked out from the saved workouts.
enum LiftProgress {

    /// How one exercise went on one day.
    struct Point: Equatable {
        var date: Date
        var log: SetLog
        /// Heaviest weight used, 0 for bodyweight.
        var topKg: Double
        /// Estimated one-rep max from the best set (Epley), 0 without a weight.
        var estimatedMaxKg: Double
        /// Most reps, seconds, rounds or minutes in one set.
        var bestAmount: Int
        var volumeKg: Double
    }

    struct Record: Equatable {
        var label: String
        var value: String
        var date: Date
    }

    struct Lift: Equatable, Identifiable {
        var name: String
        var kind: TrainingPlan.Kind
        var perHand: Bool
        /// Oldest first, one per day.
        var points: [Point]
        var id: String { name.lowercased() }

        var latest: Point { points[points.count - 1] }
        var isWeighted: Bool { kind == .reps && points.contains { $0.topKg > 0 } }
        /// On an assisted machine the weight helps you, so less is better.
        var isAssisted: Bool { name.lowercased().contains("assisted") }

        var unit: String {
            switch kind {
            case .reps:    return "reps"
            case .seconds: return "sec"
            case .rounds:  return "rounds"
            case .minutes: return "min"
            }
        }

        /// What the chart plots.
        func value(_ point: Point) -> Double { isWeighted ? point.topKg : Double(point.bestAmount) }

        var chartTitle: String {
            guard isWeighted else { return "Best set, \(unit)" }
            return (isAssisted ? "Assistance, kg" : "Top weight, kg") + (perHand ? " each hand" : "")
        }

        /// The latest day beat every day before it.
        var isNewBest: Bool {
            guard points.count > 1 else { return false }
            let earlier = points.dropLast()
            if !isWeighted { return latest.bestAmount > earlier.map(\.bestAmount).max() ?? 0 }
            if isAssisted {
                let least = earlier.map(\.topKg).filter { $0 > 0 }.min() ?? 0
                return latest.topKg > 0 && latest.topKg < least
            }
            return latest.topKg > earlier.map(\.topKg).max() ?? 0
                || latest.estimatedMaxKg > (earlier.map(\.estimatedMaxKg).max() ?? 0) + 0.01
        }

        /// The best days. The first day a best was reached keeps it.
        var records: [Record] {
            func first(_ score: (Point) -> Double) -> Point? {
                points.reduce(nil) { best, point in
                    guard score(point) > 0 else { return best }
                    guard let best else { return point }
                    return score(point) > score(best) ? point : best
                }
            }
            let hand = perHand ? " each hand" : ""
            guard isWeighted else {
                return first { Double($0.bestAmount) }.map {
                    [Record(label: "Best set", value: "\($0.bestAmount) \(unit)", date: $0.date)]
                } ?? []
            }
            if isAssisted {
                return first { $0.topKg > 0 ? 1000 - $0.topKg : 0 }.map {
                    [Record(label: "Least assistance", value: "\(SetLog.format($0.topKg)) kg", date: $0.date)]
                } ?? []
            }
            var found: [Record] = []
            if let p = first(\.topKg) {
                let reps = p.log.sets.filter { $0.weightKg == p.topKg }.map(\.reps).max() ?? 0
                found.append(Record(label: "Heaviest", value: "\(SetLog.format(p.topKg)) kg\(hand) × \(reps)", date: p.date))
            }
            if let p = first(\.estimatedMaxKg) {
                found.append(Record(label: "Estimated 1-rep max",
                                    value: "\(SetLog.format((p.estimatedMaxKg * 10).rounded() / 10)) kg\(hand)", date: p.date))
            }
            if let p = first(\.volumeKg) {
                found.append(Record(label: "Most in a day", value: "\(SetLog.format(p.volumeKg.rounded())) kg", date: p.date))
            }
            return found
        }
    }

    /// Every exercise in the history, most recently done first.
    static func lifts(in workouts: [WorkoutSession], calendar: Calendar = .current) -> [Lift] {
        let newest = workouts.sorted { $0.date > $1.date }
        var names: [String] = []
        var seen = Set<String>()
        for exercise in newest.flatMap({ $0.gymExercises.sorted { $0.order < $1.order } })
        where seen.insert(exercise.name.lowercased()).inserted {
            names.append(exercise.name)
        }

        return names.compactMap { name in
            var byDay: [Date: SetLog] = [:]
            var kind: TrainingPlan.Kind?
            var perHand = false
            for past in Progression.history(for: name, in: newest) where !past.log.sets.isEmpty {
                if kind == nil {
                    kind = past.log.kind
                    perHand = past.log.perHand
                }
                // Seconds and reps can't share a chart, so older logs of another kind are left out.
                guard past.log.kind == kind else { continue }
                let day = calendar.startOfDay(for: past.date)
                if var log = byDay[day] {
                    log.sets += past.log.sets
                    byDay[day] = log
                } else {
                    byDay[day] = past.log
                }
            }
            guard let kind else { return nil }
            let points = byDay.keys.sorted().map { point(on: $0, byDay[$0]!) }
            return Lift(name: name, kind: kind, perHand: perHand, points: points)
        }
    }

    // MARK: - For the coach

    static let coachLifts = 12
    static let coachDays = 3

    /// One line per exercise, most recently done first: its last few days and its best.
    static func coachLines(_ workouts: [WorkoutSession], calendar: Calendar = .current) -> [String] {
        lifts(in: workouts, calendar: calendar).prefix(coachLifts).map { lift in
            let recent = lift.points.suffix(coachDays).reversed().map { point in
                let felt = point.log.effort.map { ", felt \($0.label)" } ?? ""
                return "\(CoachMemoryEngine.shortDate(point.date)): \(point.log.summary)\(felt)"
            }
            let best = lift.records.first.map { ". \($0.label): \($0.value)" } ?? ""
            return "\(lift.name): \(recent.joined(separator: "; "))\(best)"
        }
    }

    private static func point(on date: Date, _ log: SetLog) -> Point {
        let estimates = log.sets.map { set -> Double in
            guard log.kind == .reps, let kg = set.weightKg, kg > 0, set.reps > 0 else { return 0 }
            return set.reps == 1 ? kg : kg * (1 + Double(set.reps) / 30)
        }
        return Point(date: date, log: log, topKg: log.heaviestKg, estimatedMaxKg: estimates.max() ?? 0,
                     bestAmount: log.sets.map(\.reps).max() ?? 0, volumeKg: log.volumeKg)
    }
}
