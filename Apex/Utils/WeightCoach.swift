import Foundation

/// Lets the AI pick the next weights: what it is told, the weights it may choose from, and how its
/// answer is checked. `Progression` sets the limits and stands in when there is no usable answer.
enum WeightCoach {

    /// One exercise the AI can set a weight for.
    struct Lift: Equatable {
        var name: String
        var target: String
        /// Newest first.
        var past: [Progression.Past]
        /// What the plan's rules would do.
        var rule: Progression.Suggestion
        /// The only weights accepted, lowest first.
        var choices: [Double]
        /// Identifies the history the choice was made from, so an edited session makes it out of date.
        var basis: String
    }

    struct Pick: Codable, Equatable {
        var weightKg: Double
        var reason: String
        var basis: String
    }

    /// The weights picked for one session, kept so they work with no signal.
    struct Picks: Codable, Equatable {
        var sessionKey: String
        var byExercise: [String: Pick]
        /// What else the choice rested on, from `situation`.
        var situation = ""
    }

    struct Body: Equatable {
        var weightKg = 0.0
        var sleepHours = 0.0
        var averageSleep = 0.0
        var hrv = 0.0
        var averageHRV = 0.0
        /// 1 to 5, or 0 with no check-in today.
        var energy = 0
    }

    struct Tennis: Equatable {
        var date: Date
        var minutes: Int
        var isMatch: Bool
    }

    static let pastSessionsSent = 6
    static let maxReasonLength = 110

    // MARK: - Limits

    /// The exercises in a session that have been lifted before. First weights, and weights the plan fixes
    /// for the date, are left out.
    static func lifts(for session: TrainingPlan.Session, history workouts: [WorkoutSession]) -> [Lift] {
        session.exercises.compactMap { planned in
            let kind = planned.kind ?? .reps
            guard planned.bodyweight != true, kind == .reps || kind == .seconds,
                  session.datedWeights[planned.name] == nil else { return nil }
            return lift(planned, past: Progression.history(for: planned.name, in: workouts))
        }
    }

    static func lift(_ planned: TrainingPlan.Exercise, past: [Progression.Past]) -> Lift? {
        let step = planned.stepKg ?? Progression.defaultStepKg
        let assisted = Progression.isAssisted(planned.name)
        guard let rule = Progression.next(history: past, reps: planned.reps, stepKg: step, assisted: assisted),
              let index = past.firstIndex(where: { $0.log.workingKg != nil }),
              let current = past[index].log.workingKg else { return nil }

        // Getting harder has to be earned under the rules. Holding, or up to two steps easier, is always allowed.
        let easier = assisted ? step : -step
        let options = [current + 2 * easier, current + easier, current, rule.weightKg]
        let choices = Array(Set(options.filter { $0 > 0 })).sorted()

        var target = "\(max(planned.sets, 1)) x \(planned.reps) \(planned.kind == .seconds ? "sec" : "reps")"
        if planned.perHand == true { target += ", weight per hand" }
        if planned.perSide == true { target += ", each side" }
        if assisted { target += ". Assisted machine: the kg is help, so fewer kg is harder and more kg is easier" }
        let latest = past[index]
        return Lift(name: planned.name, target: target, past: past, rule: rule, choices: choices,
                    basis: "\(TrainingPlan.dayString(latest.date))|\(latest.log.summary)|\(latest.log.effort?.rawValue ?? "")")
    }

    // MARK: - Prompt

    static let systemPrompt = """
    You are an experienced strength coach who also trains tennis players. Choose the working weight for each lift in today's session.

    On an assisted machine "go up" means less help and "drop" means more help.

    For each lift, pick exactly one number from its "Choose from" list. Use the whole picture, not only the last set:
    - Reps hit with effort Easy or Right: usually go up when a higher weight is offered.
    - Reps hit but Hard, or short of the 2-3 good reps the athlete should have left: usually hold.
    - A rep or two missed once, with a clear cause such as poor sleep or a match the day before: holding can beat dropping. Repeated misses: drop.
    - Protect the legs and the hitting shoulder when tennis is close, above all a match.
    - A long gap since the lift was last done: hold or drop.
    - Respect every goal, injury and limitation listed. Pain or injury near a lift: drop.
    - Missing data means unknown. Never guess at it or mention it as a cause.

    Reply with only this JSON, one entry per lift, in the same order:
    {"lifts":[{"n":1,"kg":12.5,"why":"All 10s and it felt easy"}]}
    "why" is one short plain sentence to the athlete, under 15 words, that names the real reason from the data.
    """

    static func dataBlock(session: TrainingPlan.Session, lifts: [Lift], rules: [String], memories: [CoachMemoryEngine.Item],
                          body: Body, tennis: [Tennis], upcoming: [String], calendar: Calendar = .current) -> String {
        let today = session.date
        var lines = ["TODAY: \(CoachMemoryEngine.shortDate(today)), \(session.name)"]
        if let note = session.note { lines.append("Plan's note for today: \(note)") }

        for (index, lift) in lifts.enumerated() {
            lines.append("\nLIFT \(index + 1): \(lift.name), today \(lift.target)")
            for past in lift.past.prefix(pastSessionsSent) {
                lines.append("- \(daysAgo(past.date, from: today, calendar: calendar)): \(describe(past.log))")
            }
            lines.append("Plan's rule: \(SetLog.format(lift.rule.weightKg)) kg (\(lift.rule.reason))")
            lines.append("Choose from: \(lift.choices.map(SetLog.format).joined(separator: ", "))")
        }

        let recovery = describe(body)
        if !recovery.isEmpty { lines.append("\nBODY: " + recovery.joined(separator: "; ")) }

        let played = tennis.sorted { $0.date > $1.date }.map {
            "\(daysAgo($0.date, from: today, calendar: calendar)) \($0.isMatch ? "match" : "practice")"
                + ($0.minutes > 0 ? " \($0.minutes) min" : "")
        }
        if !played.isEmpty { lines.append("\nTENNIS PLAYED: " + played.joined(separator: "; ")) }
        if !upcoming.isEmpty { lines.append("COMING UP: " + upcoming.joined(separator: "; ")) }

        let known = CoachMemoryEngine.selectForPrompt(memories.filter { $0.isActive(on: today, calendar: calendar) })
        if !known.isEmpty {
            lines.append("\nGOALS AND NOTES:")
            lines += known.map { "- \($0.kind.label): \($0.text)" }
        }
        if !rules.isEmpty {
            lines.append("\nPLAN RULES:")
            lines += rules.map { "- \($0)" }
        }
        return lines.joined(separator: "\n")
    }

    private static func describe(_ log: SetLog) -> String {
        var text = log.summary
        if let reps = log.targetReps, let sets = log.targetSets { text += ", target \(sets) x \(reps)" }
        if let effort = log.effort { text += ", felt \(effort.label)" }
        return text
    }

    private static func describe(_ body: Body) -> [String] {
        func one(_ value: Double) -> String { String(format: "%.1f", value) }
        var parts: [String] = []
        if body.sleepHours > 0 {
            parts.append("slept \(one(body.sleepHours)) h" + (body.averageSleep > 0 ? " (7-day average \(one(body.averageSleep)))" : ""))
        }
        if body.hrv > 0 {
            parts.append("HRV \(Int(body.hrv)) ms" + (body.averageHRV > 0 ? " (7-day average \(Int(body.averageHRV)))" : ""))
        }
        if body.energy > 0 { parts.append("energy \(body.energy) of 5") }
        if body.weightKg > 0 { parts.append("body weight \(one(body.weightKg)) kg") }
        return parts
    }

    private static func daysAgo(_ date: Date, from today: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: today)).day ?? 0
        switch days {
        case ...0: return "today"
        case 1:    return "yesterday"
        default:   return "\(days) days ago"
        }
    }

    // MARK: - Answer

    /// The usable picks in a reply. A lift that is missing, repeated, has no reason, or has a weight that
    /// was not offered is left out, and the rules decide it.
    static func parse(_ reply: String, lifts: [Lift]) -> [String: Pick] {
        guard let open = reply.firstIndex(of: "{"), let close = reply.lastIndex(of: "}"), open < close,
              let json = try? JSONSerialization.jsonObject(with: Data(reply[open...close].utf8)) as? [String: Any],
              let entries = json["lifts"] as? [[String: Any]] else { return [:] }

        var seen = Set<Int>()
        var repeated = Set<Int>()
        for case let n? in entries.map({ ($0["n"] as? NSNumber)?.intValue }) where !seen.insert(n).inserted {
            repeated.insert(n)
        }

        var picks: [String: Pick] = [:]
        for entry in entries {
            guard let n = (entry["n"] as? NSNumber)?.intValue, !repeated.contains(n), lifts.indices.contains(n - 1),
                  let kg = (entry["kg"] as? NSNumber)?.doubleValue,
                  let why = (entry["why"] as? String).map(tidy), !why.isEmpty else { continue }
            let lift = lifts[n - 1]
            guard let weight = lift.choices.first(where: { abs($0 - kg) < 0.01 }) else { continue }
            picks[lift.name] = Pick(weightKg: weight, reason: why, basis: lift.basis)
        }
        return picks
    }

    private static func tidy(_ reason: String) -> String {
        let line = reason.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > maxReasonLength ? String(line.prefix(maxReasonLength - 3)) + "..." : line
    }

    /// The AI's pick for a lift if it still fits what is logged, otherwise the rules' weight.
    static func decide(_ lift: Lift, picks: Picks?, sessionKey: String) -> Progression.Suggestion {
        if let picks, picks.sessionKey == sessionKey, let pick = picks.byExercise[lift.name],
           pick.basis == lift.basis, lift.choices.contains(pick.weightKg) {
            return Progression.Suggestion(weightKg: pick.weightKg, reason: "AI: \(pick.reason)")
        }
        return Progression.Suggestion(weightKg: lift.rule.weightKg, reason: "Plan's rule: \(lift.rule.reason)")
    }

    /// True when any lift still has no current pick, or your energy, notes or tournament changed since.
    static func needsPicks(_ lifts: [Lift], picks: Picks?, sessionKey: String, situation: String = "") -> Bool {
        guard !lifts.isEmpty else { return false }
        guard let picks, picks.sessionKey == sessionKey, picks.situation == situation else { return true }
        return lifts.contains { picks.byExercise[$0.name]?.basis != $0.basis }
    }

    /// Things that can change during the day and should make the AI choose again, such as a note about a sore shoulder.
    static func situation(energy: Int, memories: [CoachMemoryEngine.Item], tournament: String?, on date: Date) -> String {
        let notes = memories.filter { $0.isActive(on: date) }.map(\.text).sorted()
        return (["\(energy)", tournament ?? ""] + notes).joined(separator: "|")
    }
}

/// The latest picks. Only one session's are kept.
enum WeightPicksStore {
    private static let key = "apex_weight_picks"

    static func load(_ defaults: UserDefaults = .standard) -> WeightCoach.Picks? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WeightCoach.Picks.self, from: $0) }
    }

    static func save(_ picks: WeightCoach.Picks, _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(picks) { defaults.set(data, forKey: key) }
    }
}
