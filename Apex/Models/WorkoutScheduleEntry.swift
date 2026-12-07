import Foundation
import SwiftData

@Model
final class WorkoutScheduleEntry {
    var dayOfWeek: Int       // 1=Sunday, 2=Monday, …, 7=Saturday (matches Calendar weekday)
    var workoutTypeRaw: String
    var isEnabled: Bool
    /// Minutes since midnight, when a time was given ("tennis at 11:30").
    var startMinutes: Int?
    /// First day this applies, for a schedule change that starts later in the week.
    var startsOn: Date?
    /// Set when the coach added or changed this from chat, so it shows in Coach Memory and can be undone there.
    var addedByCoach: Bool = false

    var workoutType: WorkoutType {
        get { WorkoutType(rawValue: workoutTypeRaw) ?? .other }
        set { workoutTypeRaw = newValue.rawValue }
    }

    init(dayOfWeek: Int, workoutType: WorkoutType, startMinutes: Int? = nil, startsOn: Date? = nil, addedByCoach: Bool = false) {
        self.dayOfWeek = dayOfWeek
        self.workoutTypeRaw = workoutType.rawValue
        self.isEnabled = true
        self.startMinutes = startMinutes
        self.startsOn = startsOn
        self.addedByCoach = addedByCoach
    }

    /// Planned on `date`: enabled, and its start date (if any) has come.
    func isActive(on date: Date, calendar: Calendar = .current) -> Bool {
        guard isEnabled else { return false }
        guard let startsOn else { return true }
        return calendar.startOfDay(for: startsOn) <= calendar.startOfDay(for: date)
    }

    var planItem: PlanUpdateEngine.ScheduleItem { .init(type: workoutType, startMinutes: startMinutes) }

    /// "at 11:30 from Wed 18 Nov", or empty.
    var timingLabel: String {
        var parts: [String] = []
        if let startMinutes { parts.append("at \(PlanUpdateEngine.clock(startMinutes))") }
        if let startsOn { parts.append("from \(CoachMemoryEngine.shortDate(startsOn))") }
        return parts.joined(separator: " ")
    }
}

extension WorkoutScheduleEntry {
    /// Adds the session on each day of `change`, or turns it on and sets its time and start date if it is already there.
    /// Used for changes the coach makes from chat and for weekly review suggestions. Never removes anything.
    /// Returns how each touched day looked before, for `restore`.
    @discardableResult
    static func apply(_ change: PlanUpdateEngine.ScheduleChange, to entries: [WorkoutScheduleEntry], in context: ModelContext) -> [Snapshot] {
        var before: [Snapshot] = []
        for day in change.days {
            let existing = entries.first(where: { $0.dayOfWeek == day && $0.workoutType == change.type })
            before.append(Snapshot(day: day, type: change.type.rawValue, entry: existing))
            if let existing {
                existing.isEnabled = true
                existing.startMinutes = change.startMinutes ?? existing.startMinutes
                existing.startsOn = change.startsOn
                existing.addedByCoach = true
            } else {
                context.insert(WorkoutScheduleEntry(dayOfWeek: day, workoutType: change.type,
                                                    startMinutes: change.startMinutes, startsOn: change.startsOn,
                                                    addedByCoach: true))
            }
        }
        return before
    }

    /// One day of the schedule before a change: gone (`existed` false) or its old settings.
    struct Snapshot: Codable, Equatable {
        var day: Int
        var type: String
        var existed: Bool
        var isEnabled = false
        var startMinutes: Int?
        var startsOn: Date?
        var addedByCoach = false

        init(day: Int, type: String, entry: WorkoutScheduleEntry?) {
            self.day = day
            self.type = type
            self.existed = entry != nil
            if let entry {
                isEnabled = entry.isEnabled
                startMinutes = entry.startMinutes
                startsOn = entry.startsOn
                addedByCoach = entry.addedByCoach
            }
        }
    }

    /// Puts the schedule back the way `apply` found it.
    static func restore(_ snapshots: [Snapshot], to entries: [WorkoutScheduleEntry], in context: ModelContext) {
        for snap in snapshots {
            guard let entry = entries.first(where: { $0.dayOfWeek == snap.day && $0.workoutTypeRaw == snap.type }) else { continue }
            if !snap.existed {
                context.delete(entry)
                continue
            }
            entry.isEnabled = snap.isEnabled
            entry.startMinutes = snap.startMinutes
            entry.startsOn = snap.startsOn
            entry.addedByCoach = snap.addedByCoach
        }
    }
}
