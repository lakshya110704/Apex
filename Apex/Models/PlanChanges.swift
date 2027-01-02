import Foundation

/// What you changed about the planned sessions: moves, skips and a coming tournament. The plan itself is
/// never edited, so everything here can be put back. Days are "yyyy-MM-dd" strings.
struct PlanChanges: Codable, Equatable {
    static let key = "apex_plan_changes"

    /// A gym session's own day to the day it was moved to.
    var moves: [String: String] = [:]
    /// "yyyy-MM-dd/Gym" or ".../Tennis". A moved gym session is listed under its own day.
    var skipped: Set<String> = []
    /// First day of the next tournament.
    var tournament: String?

    static func decode(_ data: Data) -> PlanChanges {
        (try? JSONDecoder().decode(PlanChanges.self, from: data)) ?? PlanChanges()
    }

    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    static func load(_ defaults: UserDefaults = .standard) -> PlanChanges {
        decode(defaults.data(forKey: key) ?? Data())
    }

    func save(_ defaults: UserDefaults = .standard) { defaults.set(data, forKey: Self.key) }

    // MARK: - Moving and skipping

    /// Whose gym session is on `day`: one moved here, else its own unless that was moved away.
    func origin(on day: String) -> String? {
        if let moved = moves.first(where: { $0.value == day }) { return moved.key }
        return moves[day] == nil ? day : nil
    }

    /// Moving a session back to its own day undoes the move.
    mutating func move(_ origin: String, to day: String) {
        moves[origin] = day == origin ? nil : day
    }

    func isSkipped(_ day: String, _ type: WorkoutType) -> Bool {
        skipped.contains("\(day)/\(type.rawValue)")
    }

    mutating func setSkipped(_ isOn: Bool, _ day: String, _ type: WorkoutType) {
        if isOn { skipped.insert("\(day)/\(type.rawValue)") } else { skipped.remove("\(day)/\(type.rawValue)") }
    }

    // MARK: - Tournament week

    /// Half the sets and no intervals: the six days before the first match, to the end of its week (Sunday).
    func isTournamentWeek(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard let tournament, let first = TrainingPlan.date(tournament, calendar: calendar),
              let start = calendar.date(byAdding: .day, value: -6, to: first),
              let end = calendar.date(byAdding: .day, value: (8 - calendar.component(.weekday, from: first)) % 7, to: first)
        else { return false }
        let day = TrainingPlan.dayString(date, calendar: calendar)
        return day >= TrainingPlan.dayString(start, calendar: calendar)
            && day <= TrainingPlan.dayString(end, calendar: calendar)
    }

    /// No leg work in the two days before the first match, or on it.
    func isLegBan(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard let tournament, let first = TrainingPlan.date(tournament, calendar: calendar),
              let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                                 to: calendar.startOfDay(for: first)).day else { return false }
        return (0...2).contains(days)
    }

    private static let legWords = ["squat", "deadlift", "lunge", "leg ", "hamstring", "calf"]

    static func isLegWork(_ exercise: TrainingPlan.Exercise) -> Bool {
        let name = exercise.name.lowercased()
        return exercise.muscle == MuscleGroup.legs.rawValue || legWords.contains { name.contains($0) }
    }

    func applyTournament(to session: inout TrainingPlan.Session, calendar: Calendar = .current) {
        var notes: [String] = []
        if isTournamentWeek(session.date, calendar: calendar) {
            session.exercises.removeAll { $0.kind == .rounds }
            session.exercises = session.exercises.map { exercise in
                var e = exercise
                if (e.kind ?? .reps) == .reps || e.kind == .seconds { e.sets = (e.sets + 1) / 2 }
                return e
            }
            notes.append("Tournament week: half the sets, no intervals.")
            session.note = nil  // the plan's note gives the normal sets and rounds
        }
        if isLegBan(session.date, calendar: calendar) {
            session.exercises.removeAll(where: Self.isLegWork)
            notes.append("No leg work this close to your matches.")
        }
        if !notes.isEmpty {
            session.note = (notes + [session.note].compactMap { $0 }).joined(separator: " ")
        }
    }

    // MARK: - The schedule with these changes

    /// `types` is what the weekly schedule has on `date`. Returns what is really planned that day.
    func adjust(_ types: [WorkoutType], on date: Date, plan: TrainingPlan?, calendar: Calendar = .current) -> [WorkoutType] {
        let day = TrainingPlan.dayString(date, calendar: calendar)
        var result = types.filter { $0 == .gym || !isSkipped(day, $0) }
        guard let origin = origin(on: day), !isSkipped(origin, .gym) else {
            return result.filter { $0 != .gym }
        }
        // A tournament can leave a session with nothing in it.
        if let plan, let originDate = TrainingPlan.date(origin, calendar: calendar),
           plan.session(on: originDate, calendar: calendar) != nil,
           plan.session(on: date, changes: self, calendar: calendar) == nil {
            return result.filter { $0 != .gym }
        }
        if origin != day && !result.contains(.gym) { result.append(.gym) }
        return result
    }

    static func planned(on date: Date, entries: [WorkoutScheduleEntry], changes: PlanChanges,
                        plan: TrainingPlan?, calendar: Calendar = .current) -> [WorkoutType] {
        let weekday = calendar.component(.weekday, from: date)
        let types = entries.filter { $0.dayOfWeek == weekday && $0.isActive(on: date, calendar: calendar) }
            .map(\.workoutType)
        return changes.adjust(types, on: date, plan: plan, calendar: calendar)
    }
}

extension TrainingPlan {
    /// The gym session on `date` once moves, skips and a tournament are applied. It keeps the key of
    /// its own day, so a moved session still counts as that session.
    func session(on date: Date, changes: PlanChanges, calendar: Calendar = .current) -> Session? {
        guard let origin = changes.origin(on: Self.dayString(date, calendar: calendar)),
              !changes.isSkipped(origin, .gym),
              let originDate = Self.date(origin, calendar: calendar),
              var found = session(on: originDate, calendar: calendar) else { return nil }
        found.date = date
        changes.applyTournament(to: &found, calendar: calendar)
        return found.exercises.isEmpty ? nil : found
    }

    /// What the plan has on `date`, as a line for the daily plan, so it adds no training of its own.
    func dayLine(on date: Date, changes: PlanChanges, gymAt: Int? = nil, calendar: Calendar = .current) -> String {
        if let session = session(on: date, changes: changes, calendar: calendar) {
            // The day's own time, else the one the schedule set, else the plan's usual gym time.
            let weekday = calendar.component(.weekday, from: date)
            let gym = schedule?.filter { $0.type == WorkoutType.gym.rawValue && $0.minutes != nil } ?? []
            let minutes = gymAt ?? (gym.first { $0.weekday == weekday } ?? gym.first)?.minutes
            let time = minutes.map { " at \(PlanUpdateEngine.clock($0))" } ?? ""
            return "Training plan today: gym session \(session.name)\(time)"
        }
        let note = restNote(on: date, calendar: calendar).map { " (\($0))" } ?? ""
        return "Training plan today: no gym session\(note)"
    }

    func nextSession(after date: Date, changes: PlanChanges, calendar: Calendar = .current) -> Session? {
        for offset in 1...14 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: date) else { continue }
            if let found = session(on: day, changes: changes, calendar: calendar) { return found }
        }
        return nil
    }
}
