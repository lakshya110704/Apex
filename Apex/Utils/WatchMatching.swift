import Foundation
import SwiftData

/// A session logged in Apex and the same one recorded on Apple Watch become one: the logged sets stay,
/// and the Watch adds its time, heart rate and calories.
enum WatchMatching {
    struct Watch: Equatable {
        var uuid: String
        var type: WorkoutType
        var start: Date
        var minutes: Int
        var heartRate = 0
        var calories = 0
    }

    struct Match {
        var watch: Watch
        var logged: WorkoutSession
        /// The copy made by the Import button, with nothing added to it since.
        var duplicate: WorkoutSession?
    }

    /// Imported from the Watch and left as it came.
    static func isBareImport(_ session: WorkoutSession) -> Bool {
        session.importedFromHealthKit && session.planKey == nil && session.gymExercises.isEmpty
            && session.tennisDetailsJSON == nil && session.notes.isEmpty
    }

    /// Gym and tennis only, same type and same day, one to one, closest start times first.
    static func matches(watch: [Watch], sessions: [WorkoutSession], calendar: Calendar = .current) -> [Match] {
        let open = sessions.filter {
            ($0.type == .gym || $0.type == .tennis) && $0.healthKitUUID == nil && !$0.importedFromHealthKit
        }
        var bare: [String: WorkoutSession] = [:]
        var taken: Set<String> = []
        for session in sessions {
            guard let uuid = session.healthKitUUID else { continue }
            if isBareImport(session) { bare[uuid] = session } else { taken.insert(uuid) }
        }
        let pairs = watch.filter { !taken.contains($0.uuid) }.flatMap { w in
            open.filter { $0.type == w.type && calendar.isDate($0.date, inSameDayAs: w.start) }
                .map { (w, $0) }
        }.sorted { abs($0.0.start.timeIntervalSince($0.1.date)) < abs($1.0.start.timeIntervalSince($1.1.date)) }

        var usedWatch: Set<String> = []
        var usedSessions: Set<UUID> = []
        var found: [Match] = []
        for (w, session) in pairs where !usedWatch.contains(w.uuid) && !usedSessions.contains(session.id) {
            usedWatch.insert(w.uuid)
            usedSessions.insert(session.id)
            found.append(Match(watch: w, logged: session, duplicate: bare[w.uuid]))
        }
        return found
    }

    /// Copies the Watch's numbers onto the logged session and removes the imported copy.
    /// Returns the XP that copy had earned, to be taken back.
    static func apply(_ match: Match, in context: ModelContext) -> Int {
        let session = match.logged
        session.healthKitUUID = match.watch.uuid
        session.durationMinutes = max(match.watch.minutes, 1)
        session.averageHeartRate = match.watch.heartRate > 0 ? match.watch.heartRate : (match.duplicate?.averageHeartRate ?? 0)
        session.caloriesBurned = match.watch.calories
        guard let duplicate = match.duplicate else { return 0 }
        let xp = duplicate.xpEarned
        context.delete(duplicate)
        return xp
    }
}
