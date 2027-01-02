import Foundation

/// Weigh-ins, and the plan's rule for when weight has not moved: cut 150 calories after two to three weeks.
enum WeightCheck {
    static let cut = 150
    /// Never suggests a daily target below this.
    static let lowestCalories = 1800
    /// Less than this lost over two weeks or more counts as not moving.
    static let flatKg = 0.5

    struct Reading: Equatable {
        /// "yyyy-MM-dd"
        var day: String
        var kg: Double
    }

    struct Stall: Equatable {
        var weeks: Int
        var fromKg: Double
        var toKg: Double
        var newCalories: Int
    }

    /// One reading a day, oldest first. A weigh-in typed in Apex wins over Health for its day.
    static func merge(health: [Reading], typed: [String: Double]) -> [Reading] {
        var byDay: [String: Double] = [:]
        for reading in health { byDay[reading.day] = reading.kg }
        byDay.merge(typed) { _, mine in mine }
        return byDay.keys.sorted().map { Reading(day: $0, kg: byDay[$0]!) }
    }

    /// Compares the last week's weigh-ins with those from two to three and a half weeks before the latest one.
    /// `answered` is when you last accepted or dismissed the suggestion; only weigh-ins since count.
    static func stall(_ readings: [Reading], target: Int, answered: Date? = nil, now: Date = Date(),
                      calendar: Calendar = .current) -> Stall? {
        guard target - cut >= lowestCalories else { return nil }
        let since = answered.map { TrainingPlan.dayString($0, calendar: calendar) } ?? ""
        let today = calendar.startOfDay(for: now)
        func age(_ reading: Reading) -> Int? {
            TrainingPlan.date(reading.day, calendar: calendar).flatMap {
                calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: today).day
            }
        }
        let dated = readings.filter { $0.day >= since }.compactMap { r in age(r).map { (age: $0, kg: r.kg) } }
            .filter { $0.age >= 0 }
        guard let latest = dated.map(\.age).min(), latest <= 10 else { return nil }
        let recent = dated.filter { $0.age < latest + 7 }
        let before = dated.filter { $0.age >= latest + 14 && $0.age <= latest + 25 }
        guard !before.isEmpty else { return nil }
        func average(_ items: [(age: Int, kg: Double)]) -> Double { items.map(\.kg).reduce(0, +) / Double(items.count) }
        let from = average(before), to = average(recent)
        guard from - to < flatKg else { return nil }
        let weeks = ((before.map(\.age).max() ?? latest) - latest) / 7
        return Stall(weeks: weeks, fromKg: from, toKg: to, newCalories: target - cut)
    }
}

/// Typed weigh-ins and the last answer to the calorie suggestion, kept in UserDefaults.
enum WeighInStore {
    static let key = "apex_weigh_ins"
    static let answeredKey = "apex_weight_check_answered"

    static func decode(_ data: Data) -> [String: Double] {
        (try? JSONDecoder().decode([String: Double].self, from: data)) ?? [:]
    }

    static func load(_ defaults: UserDefaults = .standard) -> [String: Double] {
        decode(defaults.data(forKey: key) ?? Data())
    }

    /// A weigh-in typed in the last week. Health alone can be a month old.
    static func latest(_ defaults: UserDefaults = .standard, now: Date = Date()) -> Double? {
        let cutoff = TrainingPlan.dayString(now.addingTimeInterval(-7 * 86_400))
        return load(defaults).filter { $0.key >= cutoff }.max { $0.key < $1.key }?.value
    }

    /// The weight the automatic targets use: a weigh-in typed in the last month, otherwise Health's.
    static func weight(health: Double, typed: [String: Double], now: Date = Date()) -> Double {
        let cutoff = TrainingPlan.dayString(now.addingTimeInterval(-30 * 86_400))
        return typed.filter { $0.key >= cutoff }.max { $0.key < $1.key }?.value ?? health
    }

    static func encode(_ entries: [String: Double]) -> Data { (try? JSONEncoder().encode(entries)) ?? Data() }
}
