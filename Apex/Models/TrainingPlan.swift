import Foundation

/// A personal training programme read from a private JSON file: workout templates, dated sessions,
/// the normal week after them, and daily targets. The file is never part of the repository.
struct TrainingPlan: Codable, Equatable {
    var version: Int
    var warmUp: String?
    var rules: [String]?
    var templates: [Template]
    var days: [Day]
    var weekly: Weekly?
    var schedule: [ScheduleItem]?
    var targets: Targets?
    var meals: [Meal]?
    var mealNotes: [String]?
    var history: [PastSession]?

    enum Kind: String, Codable {
        /// Repetitions, with or without weight.
        case reps
        /// Timed holds, such as a plank.
        case seconds
        /// Interval rounds, logged as one number.
        case rounds
        /// Steady cardio, logged as one number.
        case minutes
    }

    struct Exercise: Codable, Equatable {
        var name: String
        var muscle: String
        var kind: Kind?
        var sets: Int
        var reps: Int
        /// Nil when the weight is picked on the day.
        var weightKg: Double?
        var perHand: Bool?
        var perSide: Bool?
        var bodyweight: Bool?
        var stepKg: Double?
        /// Rest after each set.
        var restSeconds: Int?
        /// Interval work and recovery lengths, for `rounds`.
        var hardSeconds: Int?
        var easySeconds: Int?
        /// Rounds that grow week by week.
        var ramp: Ramp?
        /// The plan's own wording, such as "4-5 rounds" or "Set on the day".
        var target: String?
    }

    struct Ramp: Codable, Equatable {
        /// First day the ramp counts from, "yyyy-MM-dd". That week uses the exercise's own reps.
        var from: String
        var addPerWeek: Int
        var max: Int
    }

    struct Template: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var note: String?
        var exercises: [Exercise]
    }

    struct Day: Codable, Equatable {
        /// "yyyy-MM-dd"
        var date: String
        /// Nil for a rest or tennis day.
        var template: String?
        /// Sets for every lifting exercise that day, in place of the template's.
        var sets: Int?
        var note: String?
        /// Exercise name to weight or reps for this date only.
        var weights: [String: Double]?
        var reps: [String: Int]?
    }

    struct Weekly: Codable, Equatable {
        /// First day the normal week applies, "yyyy-MM-dd".
        var from: String
        /// "mon" ... "sun" to template id.
        var days: [String: String]
    }

    struct ScheduleItem: Codable, Equatable {
        /// 1 = Sunday, as in `Calendar`.
        var weekday: Int
        /// A `WorkoutType` raw value.
        var type: String
        var minutes: Int?
        var startsOn: String?
    }

    struct Targets: Codable, Equatable {
        var calories: Int?
        var protein: Int?
        var steps: Int?
        var sleepHours: Double?
    }

    struct Meal: Codable, Equatable {
        var name: String
        var food: String
        var calories: Int
        var protein: Int
    }

    struct PastSession: Codable, Equatable {
        var id: String
        var date: String
        var name: String
        var exercises: [Exercise]
    }

    /// What the plan has for one date.
    struct Session: Equatable {
        /// "yyyy-MM-dd/templateID", used to tell whether it has been done.
        var key: String
        var date: Date
        var templateID: String
        var name: String
        var note: String?
        var exercises: [Exercise]
        /// Weights the plan fixes for this date, by exercise name. They win over what was lifted last time.
        var datedWeights: [String: Double]
    }

    static func decode(_ data: Data) throws -> TrainingPlan {
        try JSONDecoder().decode(TrainingPlan.self, from: data)
    }

    /// The plan built into this copy of the app, or nil when there is none.
    static let bundled: TrainingPlan? = {
        guard let url = Bundle.main.url(forResource: "TrainingPlan", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? decode(data)
    }()

    // MARK: - Dates

    static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Noon of a "yyyy-MM-dd" day.
    static func date(_ day: String, calendar: Calendar = .current) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// Whole weeks from a "yyyy-MM-dd" day to `date`, or nil before it.
    static func weeks(from day: String, to date: Date, calendar: Calendar = .current) -> Int? {
        guard let start = Self.date(day, calendar: calendar),
              let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                                 to: calendar.startOfDay(for: date)).day,
              days >= 0 else { return nil }
        return days / 7
    }

    private static let weekdayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    private func dated(_ date: Date, calendar: Calendar) -> Day? {
        let day = Self.dayString(date, calendar: calendar)
        return days.first { $0.date == day }
    }

    /// The gym session planned for `date`. A dated entry wins over the normal week.
    func session(on date: Date, calendar: Calendar = .current) -> Session? {
        let day = Self.dayString(date, calendar: calendar)
        let entry = dated(date, calendar: calendar)
        let templateID: String?
        if let entry {
            templateID = entry.template
        } else if let weekly, day >= weekly.from {
            templateID = weekly.days[Self.weekdayNames[calendar.component(.weekday, from: date) - 1]]
        } else {
            templateID = nil
        }
        guard let templateID, let template = templates.first(where: { $0.id == templateID }) else { return nil }

        let exercises = template.exercises.map { exercise -> Exercise in
            var e = exercise
            if let sets = entry?.sets, (e.kind ?? .reps) == .reps || e.kind == .seconds { e.sets = sets }
            if let reps = entry?.reps?[e.name] {
                e.reps = reps
                e.target = nil
            } else if let ramp = e.ramp, let weeks = Self.weeks(from: ramp.from, to: date, calendar: calendar) {
                e.reps = min(e.reps + weeks * ramp.addPerWeek, ramp.max)
                e.target = nil
            }
            if let weight = entry?.weights?[e.name] { e.weightKg = weight }
            return e
        }
        return Session(key: "\(day)/\(templateID)", date: date, templateID: templateID, name: template.name,
                       note: entry?.note ?? template.note, exercises: exercises, datedWeights: entry?.weights ?? [:])
    }

    /// The note for a day with no gym session, such as "Tennis".
    func restNote(on date: Date, calendar: Calendar = .current) -> String? {
        guard session(on: date, calendar: calendar) == nil else { return nil }
        return dated(date, calendar: calendar)?.note
    }

    /// The first session after `date`, looking two weeks ahead.
    func nextSession(after date: Date, calendar: Calendar = .current) -> Session? {
        for offset in 1...14 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: date) else { continue }
            if let found = session(on: day, calendar: calendar) { return found }
        }
        return nil
    }
}
