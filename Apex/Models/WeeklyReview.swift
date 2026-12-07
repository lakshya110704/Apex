import Foundation
import SwiftData

/// The coach's review of one week (Monday to Sunday), written on request and kept on device.
@Model
final class WeeklyReview {
    var id: UUID
    /// Monday 00:00 of the week reviewed.
    var weekStart: Date
    var createdAt: Date
    var text: String
    /// Schedule changes the coach suggested, as `[schedule ...]` tags (see `WeeklyReviewEngine.parse`).
    var suggestions: [String]
    /// The suggestions applied to your weekly schedule (all of them when the review is written, minus any you undid).
    var accepted: [String]
    /// Next week's focus, also saved as a Coach Memory note for that week. Empty when the coach gave none.
    var focus: String = ""
    /// How the schedule looked before each applied suggestion, keyed by its tag, so it can be undone.
    var undoData: Data? = nil

    var undoStates: [String: [WorkoutScheduleEntry.Snapshot]] {
        get { undoData.flatMap { try? JSONDecoder().decode([String: [WorkoutScheduleEntry.Snapshot]].self, from: $0) } ?? [:] }
        set { undoData = try? JSONEncoder().encode(newValue) }
    }

    init(weekStart: Date, text: String, suggestions: [String], focus: String = "", createdAt: Date = Date()) {
        self.id = UUID()
        self.weekStart = weekStart
        self.createdAt = createdAt
        self.text = text
        self.suggestions = suggestions
        self.accepted = []
        self.focus = focus
    }
}
