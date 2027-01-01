import SwiftUI
import SwiftData

/// Move or skip the planned sessions of the next two weeks, and say when a tournament starts.
struct PlanChangesView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var entries: [WorkoutScheduleEntry]
    @Query private var workouts: [WorkoutSession]
    @AppStorage(PlanChanges.key) private var data = Data()

    private var plan: TrainingPlan? { TrainingPlan.bundled }
    private var changes: PlanChanges { .decode(data) }
    private var calendar: Calendar { .current }

    private struct Row: Identifiable {
        let id: String
        let title: String
        var detail: String? = nil
        /// The gym session's own day, for a gym row.
        var origin: String? = nil
        /// The day a skip is recorded under.
        let day: String
        let type: WorkoutType
        var skipped = false
        var movedAway = false
        var done = false
    }

    var body: some View {
        NavigationStack {
            List {
                tournamentSection
                ForEach(days, id: \.self) { date in
                    let rows = rows(on: date)
                    if !rows.isEmpty {
                        Section(date.formatted(.dateTime.weekday(.wide).day().month())) {
                            ForEach(rows) { row($0) }
                        }
                    }
                }
            }
            .navigationTitle("Move or skip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var tournamentSection: some View {
        Section {
            Toggle("Tournament coming up", isOn: Binding(
                get: { changes.tournament != nil },
                set: { isOn in update { $0.tournament = isOn ? TrainingPlan.dayString(Date()) : nil } }))
            if let first = changes.tournament.flatMap({ TrainingPlan.date($0) }) {
                DatePicker("First match", selection: Binding(
                    get: { first },
                    set: { new in update { $0.tournament = TrainingPlan.dayString(new) } }),
                           displayedComponents: .date)
            }
        } footer: {
            Text("That week has half the sets and no intervals, with no leg work in the two days before.")
        }
    }

    /// From this Monday, so a session missed earlier in the week can still be marked as skipped.
    private var days: [Date] {
        let monday = WeeklyReviewEngine.date(ofWeekday: 2)
        return (0..<21).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    private func rows(on date: Date) -> [Row] {
        let day = TrainingPlan.dayString(date)
        var rows: [Row] = []
        if let plan {
            // A session moved away from this day.
            if let target = changes.moves[day], let moved = TrainingPlan.date(target),
               let session = plan.session(on: date) {
                rows.append(Row(id: "\(day)/away", title: session.name,
                                detail: "Moved to \(moved.formatted(.dateTime.weekday(.wide).day().month()))",
                                origin: day, day: day, type: .gym, movedAway: true, done: isDone(session.key)))
            }
            if let origin = changes.origin(on: day), let originDate = TrainingPlan.date(origin),
               let session = plan.session(on: originDate) {
                let skipped = changes.isSkipped(origin, .gym)
                var detail: String?
                if origin != day { detail = "Moved from \(originDate.formatted(.dateTime.weekday(.wide)))" }
                if !skipped && plan.session(on: date, changes: changes) == nil { detail = "Off for the tournament" }
                rows.append(Row(id: "\(day)/gym", title: session.name, detail: detail, origin: origin, day: origin,
                                type: .gym, skipped: skipped, done: isDone(session.key)))
            }
        }
        let weekday = calendar.component(.weekday, from: date)
        for entry in entries where entry.dayOfWeek == weekday && entry.isActive(on: date) {
            let type = entry.workoutType
            if type == .gym && plan != nil { continue }
            let done = workouts.contains { $0.type == type && calendar.isDate($0.date, inSameDayAs: date) }
            rows.append(Row(id: "\(day)/\(type.rawValue)", title: type.rawValue, day: day, type: type,
                            skipped: changes.isSkipped(day, type), done: done))
        }
        return rows
    }

    private func row(_ row: Row) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .strikethrough(row.skipped)
                    .foregroundStyle(row.skipped || row.movedAway ? ApexColor.textSecondary : ApexColor.textPrimary)
                if let detail = row.detail {
                    Text(detail).font(.caption).foregroundStyle(ApexColor.textSecondary)
                }
            }
            Spacer()
            if row.done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(ApexColor.success)
            } else if row.movedAway, let origin = row.origin {
                Button("Move back") { update { $0.move(origin, to: origin) } }
            } else if row.skipped {
                Button("Put back") { update { $0.setSkipped(false, row.day, row.type) } }
            } else {
                Menu("Change") {
                    if let origin = row.origin {
                        Menu("Move to") {
                            ForEach(targets(for: origin), id: \.self) { date in
                                Button(date.formatted(.dateTime.weekday(.wide).day().month())) {
                                    update { $0.move(origin, to: TrainingPlan.dayString(date)) }
                                }
                            }
                        }
                    }
                    Button("Skip", role: .destructive) { update { $0.setSkipped(true, row.day, row.type) } }
                }
            }
        }
        .buttonStyle(.borderless)
    }

    /// Days from today, up to a week either side of the session's own, with no gym session of their own.
    private func targets(for origin: String) -> [Date] {
        guard let own = TrainingPlan.date(origin), let plan else { return [] }
        let today = TrainingPlan.dayString(Date())
        let current = changes.moves[origin] ?? origin
        return (-7...7).compactMap { calendar.date(byAdding: .day, value: $0, to: own) }.filter { date in
            let day = TrainingPlan.dayString(date)
            guard day >= today, day != current else { return false }
            if day == origin { return true }
            guard !changes.moves.values.contains(day) else { return false }
            return changes.moves[day] != nil || plan.session(on: date) == nil
        }
    }

    private func isDone(_ key: String) -> Bool {
        workouts.contains { $0.planKey == key }
    }

    private func update(_ change: (inout PlanChanges) -> Void) {
        var new = changes
        change(&new)
        data = new.data
    }
}
