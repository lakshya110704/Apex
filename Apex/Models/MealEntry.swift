import Foundation
import SwiftData

enum MealType: String, Codable, CaseIterable {
    case breakfast = "Breakfast"
    case lunch     = "Lunch"
    case dinner    = "Dinner"
    case snack     = "Snack"

    var systemImage: String {
        switch self {
        case .breakfast: return "sun.rise.fill"
        case .lunch:     return "sun.max.fill"
        case .dinner:    return "moon.fill"
        case .snack:     return "leaf.fill"
        }
    }

    var defaultHour: Int {
        switch self {
        case .breakfast: return 8
        case .lunch:     return 13
        case .dinner:    return 19
        case .snack:     return 16
        }
    }
}

extension TrainingPlan.Meal {
    /// What the meal is logged as, so the same one can be recognised later.
    var logDescription: String { "\(name): \(food)" }

    var mealType: MealType {
        let lower = name.lowercased()
        return MealType.allCases.first { lower.hasPrefix($0.rawValue.lowercased()) } ?? .snack
    }

    func entry(at date: Date = Date()) -> MealEntry {
        MealEntry(date: date, mealType: mealType, mealDescription: logDescription,
                  estimatedCalories: calories, proteinGrams: Double(protein))
    }

    func isLogged(in meals: [MealEntry], on date: Date = Date()) -> Bool {
        meals.contains { $0.mealDescription == logDescription && $0.date.isSameDay(as: date) }
    }
}

@Model
final class MealEntry {
    var id: UUID
    var date: Date
    var mealType: MealType
    var photoData: Data?
    var mealDescription: String
    var estimatedCalories: Int
    var proteinGrams: Double
    var carbsGrams: Double
    var fatGrams: Double
    var claudeAnalysis: String
    var xpEarned: Int

    init(
        date: Date = Date(),
        mealType: MealType = .lunch,
        photoData: Data? = nil,
        mealDescription: String = "",
        estimatedCalories: Int = 0,
        proteinGrams: Double = 0,
        carbsGrams: Double = 0,
        fatGrams: Double = 0,
        claudeAnalysis: String = "",
        xpEarned: Int = 0
    ) {
        self.id = UUID()
        self.date = date
        self.mealType = mealType
        self.photoData = photoData
        self.mealDescription = mealDescription
        self.estimatedCalories = estimatedCalories
        self.proteinGrams = proteinGrams
        self.carbsGrams = carbsGrams
        self.fatGrams = fatGrams
        self.claudeAnalysis = claudeAnalysis
        self.xpEarned = xpEarned
    }

    var macrosSummary: String {
        // Planned meals only say protein, so don't claim zero carbs and fat.
        guard hasCarbsOrFat else { return "P: \(Int(proteinGrams))g" }
        return "P: \(Int(proteinGrams))g  C: \(Int(carbsGrams))g  F: \(Int(fatGrams))g"
    }

    var hasCarbsOrFat: Bool { carbsGrams > 0 || fatGrams > 0 }
}
