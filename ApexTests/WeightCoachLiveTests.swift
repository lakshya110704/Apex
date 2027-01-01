import XCTest
@testable import Apex

/// Asks the real model about made-up athletes. Skipped unless a key is passed in, since each run costs money:
/// TEST_RUNNER_APEX_CLAUDE_KEY=... xcodebuild test -only-testing:ApexTests/WeightCoachLiveTests
final class WeightCoachLiveTests: XCTestCase {

    private struct Case {
        var name: String
        var lift = "Seated row"
        /// Newest first: days ago, reps of each set, weight, how it felt.
        var past: [(Int, [Int], Double, SetLog.Effort?)]
        var body = WeightCoach.Body(weightKg: 75, sleepHours: 7.8, averageSleep: 7.7, energy: 4)
        var tennis: [(Int, Bool)] = []
        var upcoming: [String] = []
        var notes: [String] = []
        /// Weights a sensible coach could pick.
        var fine: ClosedRange<Double>
    }

    private let cases = [
        Case(name: "easy, all reps", past: [(7, [10, 10, 10], 20, .easy), (14, [10, 10, 10], 17.5, .right)], fine: 22.5...22.5),
        Case(name: "right, all reps", past: [(7, [10, 10, 10], 20, .right)], fine: 22.5...22.5),
        Case(name: "hard, all reps", past: [(7, [10, 10, 10], 20, .hard), (14, [10, 10, 10], 20, .hard)], fine: 20...20),
        Case(name: "missed twice", past: [(7, [9, 8, 7], 22.5, .hard), (14, [9, 8, 8], 22.5, .hard), (21, [10, 10, 10], 20, .right)],
             fine: 17.5...20),
        Case(name: "one rep short after a bad night", past: [(7, [10, 10, 9], 22.5, .right), (14, [10, 10, 10], 20, .easy)],
             fine: 20...22.5),
        Case(name: "sore shoulder", lift: "Dumbbell shoulder press", past: [(7, [10, 10, 10], 10, .right)],
             notes: ["Right shoulder is sore when lifting overhead"], fine: 5...7.5),
        Case(name: "legs the day before a match", lift: "Leg press", past: [(7, [10, 10, 10], 60, .right)],
             upcoming: ["tomorrow tennis", "tournament starts tomorrow"], fine: 55...60),
        Case(name: "long gap", past: [(45, [10, 10, 10], 30, .right)], fine: 25...30),
        Case(name: "slept badly, low energy", past: [(7, [10, 10, 10], 20, .right)],
             body: .init(weightKg: 75, sleepHours: 4, averageSleep: 7.7, energy: 1), tennis: [(1, true)], fine: 15...20),
    ]

    func testTheModelChoosesSensibly() async throws {
        guard let key = ProcessInfo.processInfo.environment["APEX_CLAUDE_KEY"], !key.isEmpty else {
            throw XCTSkip("No key passed in")
        }
        let model = try XCTUnwrap(AIProvider.anthropic.weightsModel)
        let results = try await withThrowingTaskGroup(of: (Bool, String).self) { group in
            for c in cases { group.addTask { try await Self.ask(c, key: key, model: model) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        results.forEach { print("WEIGHTS", $0.1) }
        for result in results where !result.0 { XCTFail(result.1) }
    }

    private static func ask(_ c: Case, key: String, model: String) async throws -> (Bool, String) {
        let today = TrainingPlan.date("2030-03-12")!
        func day(_ ago: Int) -> Date { Calendar.current.date(byAdding: .day, value: -ago, to: today)! }
        let planned = TrainingPlan.Exercise(name: c.lift, muscle: "Back", sets: 3, reps: 10)
        let past = c.past.map { ago, reps, kg, effort in
            Progression.Past(date: day(ago), log: SetLog(kind: .reps, perHand: false, perSide: false,
                                                         sets: reps.map { .init(reps: $0, weightKg: kg) },
                                                         targetReps: 10, targetSets: 3, effort: effort))
        }
        let lift = try XCTUnwrap(WeightCoach.lift(planned, past: past))
        let session = TrainingPlan.Session(key: "k", date: today, templateID: "a", name: "Strength", note: nil,
                                           exercises: [planned], datedWeights: [:])
        let data = WeightCoach.dataBlock(
            session: session, lifts: [lift], rules: ["Finish each set with 2-3 good reps left"],
            memories: c.notes.map { .init(kind: .note, text: $0) }, body: c.body,
            tennis: c.tennis.map { .init(date: day($0.0), minutes: 90, isMatch: $0.1) }, upcoming: c.upcoming)
        let request = try AIProvider.anthropic.urlRequest(
            AIRequestSpec(system: WeightCoach.systemPrompt, messages: [AIMessage(role: .user, text: data)], maxTokens: 8000),
            apiKey: key, model: model)
        let started = Date()
        let (body, _) = try await URLSession.shared.data(for: request)
        let seconds = String(format: "%.1f s", Date().timeIntervalSince(started))
        let reply = try AIProvider.anthropic.parseReply(body)
        guard let pick = WeightCoach.parse(reply, lifts: [lift])[c.lift] else { return (false, "\(c.name): unusable: \(reply)") }
        return (c.fine.contains(pick.weightKg), "\(c.name): \(pick.weightKg) kg, \(pick.reason) (\(seconds))")
    }
}
