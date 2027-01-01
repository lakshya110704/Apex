import Foundation
import SwiftData

/// Gets the AI's weights for a session ahead of time, so they are on the phone before the gym.
@MainActor
@Observable
final class WeightPicker {
    /// How long Start waits for an answer before the plan's rules take over.
    static let startWait: TimeInterval = 10

    private var running: (id: UUID, sessionKey: String)?

    /// Asks the AI when the saved picks are missing or out of date. Returns when they are saved, when it
    /// fails, or after `limit` seconds. A slow answer is still saved for later.
    func prepare(_ session: TrainingPlan.Session, claude: ClaudeService, healthKit: HealthKitService,
                 context: ModelContext, limit: TimeInterval = 120) async {
        if running?.sessionKey != session.key {
            guard claude.canPickWeights else { return }
            let newest = SortDescriptor(\WorkoutSession.date, order: .reverse)
            let workouts = (try? context.fetch(FetchDescriptor<WorkoutSession>(sortBy: [newest]))) ?? []
            let lifts = WeightCoach.lifts(for: session, history: workouts)
            let memories = ((try? context.fetch(FetchDescriptor<CoachMemory>())) ?? []).map(\.item)
            let checkIns = (try? context.fetch(FetchDescriptor<MorningCheckIn>())) ?? []
            let energy = checkIns.first { $0.date.isToday && $0.isComplete }?.energyLevel ?? 0
            let changes = PlanChanges.load()
            let situation = WeightCoach.situation(energy: energy, memories: memories, tournament: changes.tournament,
                                                  on: session.date)
            guard WeightCoach.needsPicks(lifts, picks: WeightPicksStore.load(), sessionKey: session.key,
                                         situation: situation) else { return }

            let entries = (try? context.fetch(FetchDescriptor<WorkoutScheduleEntry>())) ?? []
            let data = WeightCoach.dataBlock(
                session: session, lifts: lifts, rules: TrainingPlan.bundled?.rules ?? [], memories: memories,
                body: .init(weightKg: healthKit.weight, sleepHours: healthKit.sleepHoursLast,
                            averageSleep: healthKit.weeklyAvgSleep, hrv: healthKit.hrv,
                            averageHRV: healthKit.weeklyAvgHRV, energy: energy),
                tennis: Self.tennis(in: workouts, before: session.date),
                upcoming: Self.upcoming(after: session.date, entries: entries, changes: changes))

            let id = UUID()
            running = (id, session.key)
            Task {
                defer { if running?.id == id { running = nil } }
                guard let reply = try? await claude.nextWeights(data: data) else { return }
                let picks = WeightCoach.parse(reply, lifts: lifts)
                guard !picks.isEmpty else { return }
                WeightPicksStore.save(.init(sessionKey: session.key, byExercise: picks, situation: situation))
            }
        }

        let deadline = Date().addingTimeInterval(limit)
        while running?.sessionKey == session.key, Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Tennis in the week before.
    private static func tennis(in workouts: [WorkoutSession], before date: Date) -> [WeightCoach.Tennis] {
        let today = Calendar.current.startOfDay(for: date)
        guard let start = Calendar.current.date(byAdding: .day, value: -7, to: today) else { return [] }
        return workouts.filter { $0.type == .tennis && $0.date >= start && $0.date <= Date() }.map {
            let details = $0.tennisDetails
            return .init(date: $0.date, minutes: $0.durationMinutes,
                         isMatch: (details?.setsWon ?? 0) + (details?.setsLost ?? 0) > 0)
        }
    }

    /// What is planned over the next three days, and a tournament that is still to come.
    private static func upcoming(after date: Date, entries: [WorkoutScheduleEntry], changes: PlanChanges) -> [String] {
        var items: [String] = []
        for offset in 0...3 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: date) else { continue }
            let types = PlanChanges.planned(on: day, entries: entries, changes: changes, plan: TrainingPlan.bundled)
                .filter { offset > 0 || $0 != .gym }
            guard !types.isEmpty else { continue }
            let name = offset == 0 ? "today" : CoachMemoryEngine.shortDate(day)
            items.append("\(name) \(types.map { $0.rawValue.lowercased() }.joined(separator: " and "))")
        }
        if let tournament = changes.tournament, tournament >= TrainingPlan.dayString(date),
           let first = TrainingPlan.date(tournament) {
            items.append("tournament starts \(CoachMemoryEngine.shortDate(first))")
        }
        return items
    }
}
