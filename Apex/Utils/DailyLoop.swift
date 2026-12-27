import Foundation

/// Pure logic for what Apex does when it opens or comes back to the screen: which check-in is due and
/// whether the day's numbers are too old to show.
enum DailyLoop {
    enum CheckIn: Equatable { case morning, evening }

    /// The day's check-in starts here, so opening Apex just after midnight doesn't use up the new day's
    /// check-in on a night that isn't over.
    static let morningStartHour = 4
    static let eveningStartHour = 19
    static let refreshAfter: TimeInterval = 15 * 60

    /// Morning comes first: without it the day has no energy level or focus.
    static func dueCheckIn(morningDone: Bool, eveningDone: Bool, now: Date = Date(), calendar: Calendar = .current) -> CheckIn? {
        let hour = calendar.component(.hour, from: now)
        if !morningDone && hour >= morningStartHour { return .morning }
        if !eveningDone && hour >= eveningStartHour { return .evening }
        return nil
    }

    /// `last` is nil until the first load after launch has finished; that load is already on its way.
    static func needsRefresh(last: Date?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let last else { return false }
        return !calendar.isDate(last, inSameDayAs: now) || now.timeIntervalSince(last) >= refreshAfter
    }
}
