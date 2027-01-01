import Foundation

/// The sets actually done for one exercise, stored with it as JSON.
struct SetLog: Codable, Equatable {
    struct Item: Codable, Equatable {
        var reps: Int
        var weightKg: Double?
    }

    var kind: TrainingPlan.Kind
    var perHand: Bool
    var perSide: Bool
    var sets: [Item]

    /// Weight moved. Both dumbbells and both sides count.
    var volumeKg: Double {
        guard kind == .reps else { return 0 }
        let each = sets.reduce(0.0) { $0 + Double($1.reps) * ($1.weightKg ?? 0) }
        return each * (perHand ? 2 : 1) * (perSide ? 2 : 1)
    }

    var heaviestKg: Double { sets.compactMap(\.weightKg).max() ?? 0 }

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
