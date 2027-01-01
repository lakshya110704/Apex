import XCTest
@testable import Apex

final class PlannedMealTests: XCTestCase {

    private let meal = TrainingPlan.Meal(name: "Lunch", food: "Rice and beans", calories: 600, protein: 25)

    func testLoggingCopiesTheMeal() {
        let entry = meal.entry()
        XCTAssertEqual(entry.mealType, .lunch)
        XCTAssertEqual(entry.estimatedCalories, 600)
        XCTAssertEqual(entry.proteinGrams, 25)
        XCTAssertEqual(entry.macrosSummary, "P: 25g")
        XCTAssertEqual(TrainingPlan.Meal(name: "Snack (afternoon)", food: "", calories: 1, protein: 1).mealType, .snack)
    }

    func testItCountsAsLoggedOnlyThatDay() {
        let today = meal.entry()
        XCTAssertTrue(meal.isLogged(in: [today]))
        XCTAssertFalse(meal.isLogged(in: [meal.entry(at: Date().addingTimeInterval(-2 * 86_400))]))
    }
}
