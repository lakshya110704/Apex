import Foundation

/// Days trained in a row, where rest days do not break the run. It ends when a planned session is
/// missed. Days skipped or moved in the app are not planned, so they do not count against you.
enum WorkoutStreak {
    /// Days off in a row that end the run even if nothing was planned on them.
    static let maxDaysOff = 6
    /// The same, when there is no weekly schedule to tell rest days from missed ones.
    static let maxDaysOffUnscheduled = 2

    static func count(workoutDates: [Date], hasSchedule: Bool, isPlanned: (Date) -> Bool,
                      now: Date = Date(), calendar: Calendar = .current) -> Int {
        let days = Set(workoutDates.map { calendar.startOfDay(for: $0) })
        guard let earliest = days.min() else { return 0 }
        let today = calendar.startOfDay(for: now)
        var cursor = today
        var run = 0
        var off = 0
        while cursor >= earliest {
            if days.contains(cursor) {
                run += 1
                off = 0
            } else if cursor != today {   // today is not over yet
                off += 1
                if hasSchedule && isPlanned(cursor) { break }
                if off > (hasSchedule ? maxDaysOff : maxDaysOffUnscheduled) { break }
            }
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = calendar.startOfDay(for: previous)
        }
        return run
    }
}
