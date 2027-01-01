import Foundation
import SwiftData

enum MuscleGroup: String, Codable, CaseIterable {
    case chest      = "Chest"
    case back       = "Back"
    case legs       = "Legs"
    case shoulders  = "Shoulders"
    case biceps     = "Biceps"
    case triceps    = "Triceps"
    case core       = "Core"
    case fullBody   = "Full Body"
    case cardio     = "Cardio"

    var systemImage: String {
        switch self {
        case .chest:     return "heart.fill"
        case .back:      return "arrow.up.backward.and.arrow.down.forward"
        case .legs:      return "figure.walk"
        case .shoulders: return "figure.arms.open"
        case .biceps:    return "hand.raised.fill"
        case .triceps:   return "hand.point.up.fill"
        case .core:      return "circle.grid.cross.fill"
        case .fullBody:  return "figure.mixed.cardio"
        case .cardio:    return "heart.circle.fill"
        }
    }
}

@Model
final class GymExercise {
    var name: String
    var muscleGroup: MuscleGroup
    var sets: Int
    var reps: Int
    var weightKg: Double
    var videoURL: String
    var order: Int
    var notes: String
    /// Set by set detail as JSON (`SetLog`). Nil for exercises logged as one sets, reps and weight line.
    var setsJSON: String?

    init(
        name: String,
        muscleGroup: MuscleGroup = .fullBody,
        sets: Int = 3,
        reps: Int = 10,
        weightKg: Double = 0,
        videoURL: String = "",
        order: Int = 0,
        notes: String = ""
    ) {
        self.name = name
        self.muscleGroup = muscleGroup
        self.sets = sets
        self.reps = reps
        self.weightKg = weightKg
        self.videoURL = videoURL
        self.order = order
        self.notes = notes
    }

    var setLog: SetLog? {
        get { setsJSON?.data(using: .utf8).flatMap { try? JSONDecoder().decode(SetLog.self, from: $0) } }
        set {
            setsJSON = newValue.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    /// An exercise logged set by set. Sets, reps and weight keep a summary for the rest of the app.
    static func logged(name: String, muscle: MuscleGroup, log: SetLog, order: Int) -> GymExercise {
        let exercise = GymExercise(name: name, muscleGroup: muscle, sets: log.sets.count,
                                   reps: log.sets.map(\.reps).max() ?? 0, weightKg: log.heaviestKg, order: order)
        exercise.setLog = log
        return exercise
    }

    /// Replaces the sets after an edit, keeping the summary in step.
    func update(log: SetLog) {
        setLog = log
        sets = log.sets.count
        reps = log.sets.map(\.reps).max() ?? 0
        weightKg = log.heaviestKg
    }

    var volumeKg: Double { setLog?.volumeKg ?? Double(sets * reps) * weightKg }

    var weightFormatted: String {
        weightKg == 0 ? "Bodyweight" : String(format: "%.1f kg", weightKg)
    }
}
