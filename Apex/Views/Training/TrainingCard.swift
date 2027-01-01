import SwiftUI
import SwiftData

/// Today's session from the training plan: start it, resume it, or see what comes next.
struct TrainingCard: View {
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workouts: [WorkoutSession]
    var gamification: GamificationService

    @State private var draft: WorkoutDraft?
    @State private var logging = false
    @State private var changing = false
    @AppStorage(PlanChanges.key) private var changesData = Data()
    @Environment(\.scenePhase) private var scenePhase
    @State private var now = Date()

    private var plan: TrainingPlan? { TrainingPlan.bundled }
    private var changes: PlanChanges { .decode(changesData) }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let draft {
                card(title: draft.name, label: "In progress",
                     detail: "\(draft.doneSets) of \(draft.totalSets) sets done") {
                    startButton("Resume") { logging = true }
                }
            } else if let plan {
                if let session = plan.session(on: now, changes: changes) {
                    todayCard(session)
                } else if let next = plan.nextSession(after: now, changes: changes) {
                    card(title: next.name,
                         label: "\(isDone(next) ? "Done early" : "Next"): \(next.date.formatted(.dateTime.weekday(.abbreviated).day().month()))",
                         detail: plan.restNote(on: now).map { "Today: \($0)" } ?? "No gym today") {
                        if !isDone(next) {
                            Button("Start early") { start(next) }
                                .font(.subheadline.bold())
                                .foregroundStyle(ApexColor.accent)
                        }
                    }
                }
            }
            if plan != nil {
                Button("Move or skip sessions") { changing = true }
                    .font(.caption.bold())
                    .foregroundStyle(ApexColor.accent)
            }
        }
        .sheet(isPresented: $changing) { PlanChangesView() }
        .onAppear(perform: reload)
        .onChange(of: scenePhase) { _, phase in if phase == .active { reload() } }
        .fullScreenCover(isPresented: $logging, onDismiss: reload) {
            if let draft = WorkoutDraftStore.load() {
                SessionLogView(gamification: gamification, draft: draft)
            }
        }
    }

    @ViewBuilder
    private func todayCard(_ session: TrainingPlan.Session) -> some View {
        let done = isDone(session)
        card(title: session.name, label: done ? "Done today" : "Today's session",
             detail: session.exercises.map(\.name).joined(separator: ", ")) {
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(ApexColor.success)
            } else {
                startButton("Start") { start(session) }
            }
        }
    }

    private func card<Action: View>(title: String, label: String, detail: String,
                                    @ViewBuilder action: () -> Action) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).apexLabel()
            Text(title)
                .apexDisplay(28)
                .foregroundStyle(ApexColor.textPrimary)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(ApexColor.textSecondary)
            action()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .apexCard()
    }

    private func startButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(ApexColor.onAccent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(ApexColor.accent)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    private func isDone(_ session: TrainingPlan.Session) -> Bool {
        workouts.contains { $0.planKey == session.key }
    }

    private func start(_ session: TrainingPlan.Session) {
        WorkoutDraftStore.save(.start(session, history: workouts))
        reload()
        logging = true
    }

    private func reload() {
        now = Date()
        draft = WorkoutDraftStore.load()
    }
}
