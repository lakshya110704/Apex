import Foundation

/// The sets actually done for one exercise, stored with it as JSON.
struct SetLog: Codable, Equatable {
    struct Item: Codable, Equatable {
        var reps: Int
        var weightKg: Double?
    }

    /// How the exercise felt, tapped after its last set.
    enum Effort: String, Codable, CaseIterable {
        case easy, right, hard

        var label: String { self == .right ? "about right" : rawValue }
    }

    var kind: TrainingPlan.Kind
    var perHand: Bool
    var perSide: Bool
    var sets: [Item]
    /// What was planned, used to tell whether every rep was hit. Nil for older logs.
    var targetReps: Int?
    var targetSets: Int?
    /// Nil when it was not tapped, and for older logs.
    var effort: Effort?

    /// Weight moved. Both dumbbells and both sides count.
    var volumeKg: Double {
        guard kind == .reps else { return 0 }
        let each = sets.reduce(0.0) { $0 + Double($1.reps) * ($1.weightKg ?? 0) }
        return each * (perHand ? 2 : 1) * (perSide ? 2 : 1)
    }

    var heaviestKg: Double { sets.compactMap(\.weightKg).max() ?? 0 }

    /// The weight the session settled on: the last set that had one.
    var workingKg: Double? { sets.compactMap(\.weightKg).last { $0 > 0 } }

    /// Every set on one line, such as "10, 10, 8 reps at 12.5 kg".
    var summary: String {
        guard let first = sets.first else { return "" }
        let unit: String
        switch kind {
        case .reps:    unit = "reps"
        case .seconds: unit = "sec"
        case .rounds:  unit = "rounds"
        case .minutes: unit = "min"
        }
        let side = perSide ? " each side" : ""
        let hand = perHand ? " each hand" : ""
        let amounts = sets.map { String($0.reps) }.joined(separator: ", ")
        guard sets.contains(where: { ($0.weightKg ?? 0) > 0 }) else { return "\(amounts) \(unit)\(side)" }
        if sets.allSatisfy({ $0.weightKg == first.weightKg }) {
            return "\(amounts) \(unit)\(side) at \(Self.format(first.weightKg ?? 0)) kg\(hand)"
        }
        let each = sets.map { "\($0.reps) at \(Self.format($0.weightKg ?? 0))" }.joined(separator: ", ")
        return "\(each) kg\(hand)\(side)"
    }

    /// "10 reps at 10 kg each hand", one per set.
    func line(_ item: Item) -> String {
        let amount: String
        switch kind {
        case .reps:    amount = "\(item.reps) reps"
        case .seconds: amount = "\(item.reps) sec"
        case .rounds:  amount = "\(item.reps) rounds"
        case .minutes: amount = "\(item.reps) min"
        }
        var text = amount + (perSide ? " each side" : "")
        if let weight = item.weightKg, weight > 0 {
            text += " at \(Self.format(weight)) kg" + (perHand ? " each hand" : "")
        }
        return text
    }

    /// 10 -> "10", 13.75 -> "13.75".
    static func format(_ kg: Double) -> String {
        kg.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }
}
