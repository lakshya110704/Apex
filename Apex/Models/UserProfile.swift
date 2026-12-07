import Foundation
import SwiftData

@Model
final class UserProfile {
    var name: String
    var xpPoints: Int
    var workoutStreak: Int
    var mealStreak: Int
    var lastWorkoutDate: Date?
    var lastMealDate: Date?
    var claudeAPIKey: String
    var githubUsername: String
    var createdAt: Date
    /// Days in a row you finished every item of the day's plan.
    var planStreak: Int = 0
    var lastPlanCompletedDate: Date?
    /// Your own daily targets from Settings. Zero means use the estimate from body weight.
    var customCalorieTarget: Int = 0
    var customProteinTarget: Int = 0

    // Computed helpers (non-persisted)
    var level: Int { LevelThresholds.level(for: xpPoints) }
    var levelProgress: Double { LevelThresholds.progress(for: xpPoints) }
    var xpForNextLevel: Int { LevelThresholds.xpForNextLevel(currentXP: xpPoints) }

    init(name: String = "", claudeAPIKey: String = "", githubUsername: String = "") {
        self.name = name
        self.xpPoints = 0
        self.workoutStreak = 0
        self.mealStreak = 0
        self.claudeAPIKey = claudeAPIKey
        self.githubUsername = githubUsername
        self.createdAt = Date()
    }
}
