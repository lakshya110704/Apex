import Foundation

/// When you usually wake and go to bed, in minutes from midnight. A bedtime earlier than the wake
/// time is after midnight. Weekend times cover Saturday and Sunday mornings and Friday and Saturday nights.
struct SleepSchedule: Codable, Equatable {
    var weekdayWake = 7 * 60
    var weekdayBed = 23 * 60
    var weekendWake = 8 * 60
    var weekendBed = 23 * 60 + 30

    func wake(on date: Date, calendar: Calendar = .current) -> Int {
        [1, 7].contains(calendar.component(.weekday, from: date)) ? weekendWake : weekdayWake
    }

    /// Tonight's bedtime, for the evening of `date`.
    func bedtime(on date: Date, calendar: Calendar = .current) -> Int {
        [6, 7].contains(calendar.component(.weekday, from: date)) ? weekendBed : weekdayBed
    }

    /// Hours from going to bed to waking, across midnight when needed.
    static func hours(bed: Int, wake: Int) -> Double {
        Double((wake - bed + 24 * 60) % (24 * 60)) / 60
    }
}

/// What Apex asked you about sleep and goals. Goals themselves are saved as Coach Memory goals.
struct SleepSetup: Codable, Equatable {
    /// Nil until you answer. Apex never assumes times you didn't give.
    var schedule: SleepSchedule?
    var skipped = false
    var goalsConfirmedAt: Date?
    /// Last night as you typed it, used only when Health has nothing for it.
    var typedDay: Date?
    var typedHours: Double = 0

    static let key = "sleepSetup"
    static let shortNight = 6.0
    static let goalsCheckDays = 30

    var needsSetup: Bool { schedule == nil && !skipped }

    static func decode(_ data: Data) -> SleepSetup {
        (try? JSONDecoder().decode(SleepSetup.self, from: data)) ?? SleepSetup()
    }

    var encoded: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    static func load(_ defaults: UserDefaults = .standard) -> SleepSetup {
        decode(defaults.data(forKey: key) ?? Data())
    }

    func save(_ defaults: UserDefaults = .standard) { defaults.set(encoded, forKey: Self.key) }

    /// Health's reading wins; otherwise what you typed today; otherwise 0 for "no data".
    func sleptHours(health: Double, on date: Date = Date(), calendar: Calendar = .current) -> Double {
        if health > 0 { return health }
        guard let typedDay, calendar.isDate(typedDay, inSameDayAs: date) else { return 0 }
        return typedHours
    }

    func goalsCheckDue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let goalsConfirmedAt else { return false }
        let days = calendar.dateComponents([.day], from: goalsConfirmedAt, to: now).day ?? 0
        return days >= Self.goalsCheckDays
    }

    /// Lines added to the plan's info. The plan is rebuilt when they change.
    func planLines(sleptHours: Double, on date: Date = Date(), calendar: Calendar = .current) -> [String] {
        var lines: [String] = []
        if let schedule {
            let wake = PlanUpdateEngine.clock(schedule.wake(on: date, calendar: calendar))
            let bed = PlanUpdateEngine.clock(schedule.bedtime(on: date, calendar: calendar))
            lines.append("Sleep: wake \(wake), in bed by \(bed)")
        }
        if sleptHours > 0 && sleptHours < Self.shortNight {
            lines.append("Recovery: short night, make today easier")
        }
        return lines
    }
}
