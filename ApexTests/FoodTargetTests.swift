import XCTest
@testable import Apex

final class FoodTargetTests: XCTestCase {

    func testLosingFatTakesCaloriesOffButKeepsAFloor() {
        XCTAssertEqual(NutritionTargets.calories(weightKg: 80, losingFat: true), 2140)
        XCTAssertEqual(NutritionTargets.calories(weightKg: 60, losingFat: true), 1800, "not under the floor")
        XCTAssertEqual(NutritionTargets.calories(weightKg: 50, losingFat: true), 1650, "never raised by the floor")
        XCTAssertEqual(NutritionTargets.calories(weightKg: 80, custom: 2500, losingFat: true), 2500)
        XCTAssertEqual(NutritionTargets.calories(weightKg: 0, losingFat: true), 0)
    }

    func testOnlyAFatLossGoalCounts() {
        func item(_ kind: CoachMemoryKind, _ text: String) -> CoachMemoryEngine.Item {
            .init(kind: kind, text: text, createdAt: Date())
        }
        XCTAssertTrue(NutritionTargets.wantsFatLoss([item(.goal, "Lose fat")]))
        XCTAssertTrue(NutritionTargets.wantsFatLoss([item(.goal, "I want to lose weight by May")]))
        XCTAssertFalse(NutritionTargets.wantsFatLoss([item(.goal, "Get stronger"), item(.note, "Lose fat")]))
    }

    func testARecentTypedWeighInWinsOverHealth() {
        let now = TrainingPlan.date("2030-03-31")!
        XCTAssertEqual(WeighInStore.weight(health: 82, typed: ["2030-03-20": 80, "2030-03-27": 79], now: now), 79)
        XCTAssertEqual(WeighInStore.weight(health: 82, typed: ["2030-01-05": 80], now: now), 82)
        XCTAssertEqual(WeighInStore.weight(health: 0, typed: [:], now: now), 0)
    }
}
