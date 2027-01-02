import SwiftUI
import SwiftData

/// Logging a planned session, one set at a time. Every change is saved at once.
struct SessionLogView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]
    var gamification: GamificationService

    @State var draft: WorkoutDraft
    @State private var confirmingDiscard = false
    @State private var setsTicked = 0
    /// Set when the draft has been finished or thrown away, so nothing writes it back.
    @State private var closed = false
    @State private var restEndsAt: Date?
    @State private var restsOver = 0
    /// The exercise whose interval timer is open.
    @State private var timing: TimedExercise?

    private struct TimedExercise: Identifiable {
        let id: Int
        let clock: IntervalClock
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let note = draft.note { info(note, icon: "info.circle") }
                    if let warmUp = TrainingPlan.bundled?.warmUp { info(warmUp, icon: "flame") }

                    ForEach(draft.exercises.indices, id: \.self) { exerciseCard($0) }

                    Button { finish() } label: {
                        Text("Finish session")
                            .font(.headline)
                            .foregroundStyle(ApexColor.onAccent)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(ApexColor.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(draft.doneSets == 0)
                    .opacity(draft.doneSets == 0 ? 0.4 : 1)

                    if let rules = TrainingPlan.bundled?.rules {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(rules, id: \.self) { Text("• \($0)") }
                        }
                        .font(.caption)
                        .foregroundStyle(ApexColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .background(ApexColor.background)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Discard", role: .destructive) { confirmingDiscard = true }
                        .foregroundStyle(ApexColor.danger)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            .confirmationDialog("Discard this session? The sets you ticked are lost.",
                                isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard session", role: .destructive) { close() }
            }
            .sensoryFeedback(.success, trigger: setsTicked)
            .sensoryFeedback(.warning, trigger: restsOver)
            .safeAreaInset(edge: .bottom) {
                if let restEndsAt {
                    RestTimerBar(endsAt: restEndsAt,
                                 adjust: { rest(until: restEndsAt.addingTimeInterval($0)) },
                                 skip: { rest(until: nil) })
                }
            }
            .task(id: restEndsAt) {
                guard let end = restEndsAt else { return }
                try? await Task.sleep(for: .seconds(max(end.timeIntervalSinceNow, 0)))
                guard !Task.isCancelled else { return }
                restEndsAt = nil
                restsOver += 1
            }
            .fullScreenCover(item: $timing) { timed in
                IntervalTimerView(clock: timed.clock) { completed in
                    let e = timed.id
                    guard completed > 0, draft.exercises.indices.contains(e),
                          !draft.exercises[e].sets.isEmpty else { return }
                    draft.exercises[e].sets[0].reps = completed
                    draft.exercises[e].sets[0].done = true
                }
            }
            .onChange(of: draft) { _, changed in
                guard !closed else { return }
                var saved = changed
                saved.updatedAt = Date()
                WorkoutDraftStore.save(saved)
            }
        }
    }

    private func info(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline)
            .foregroundStyle(ApexColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func exerciseCard(_ e: Int) -> some View {
        let exercise = draft.exercises[e]
        return VStack(alignment: .leading, spacing: 10) {
            Text(exercise.name)
                .font(.headline)
                .foregroundStyle(ApexColor.textPrimary)
            Text(subtitle(exercise))
                .font(.caption)
                .foregroundStyle(ApexColor.textSecondary)

            if let last = exercise.lastTime {
                Text(last).font(.caption).foregroundStyle(ApexColor.textSecondary)
            }
            if let reason = exercise.weightReason {
                Text(reason).font(.caption).foregroundStyle(ApexColor.accent)
            }

            ForEach(exercise.sets.indices, id: \.self) { setRow(e, $0) }

            if exercise.takesWeight, exercise.sets.allSatisfy(\.done) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("How did it feel? Right means 2-3 good reps left.")
                        .font(.caption)
                        .foregroundStyle(ApexColor.textSecondary)
                    Picker("How did it feel?", selection: $draft.exercises[e].effort) {
                        ForEach(SetLog.Effort.allCases, id: \.self) {
                            Text($0.rawValue.capitalized).tag(Optional($0))
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            if exercise.kind == .rounds, let first = exercise.sets.first, first.reps > 0 {
                let clock = IntervalClock(rounds: first.reps, hardSeconds: exercise.hardSeconds ?? 30,
                                          easySeconds: exercise.easySeconds ?? 60)
                Button("Start timer: \(clock.hardSeconds) sec hard, \(clock.easySeconds) sec easy") {
                    rest(until: nil)
                    timing = TimedExercise(id: e, clock: clock)
                }
                .font(.subheadline.bold())
                .foregroundStyle(ApexColor.accent)
            }

            if exercise.kind == .reps || exercise.kind == .seconds {
                HStack(spacing: 16) {
                    Button("Add set") { draft.addSet(exercise: e) }
                    if exercise.sets.count > 1 {
                        Button("Remove set") { draft.removeSet(exercise: e) }
                            .foregroundStyle(ApexColor.textSecondary)
                    }
                }
                .font(.caption.bold())
                .foregroundStyle(ApexColor.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .apexCard()
    }

    private func subtitle(_ exercise: DraftExercise) -> String {
        var parts: [String] = []
        if let target = exercise.target { parts.append(target) }
        if exercise.takesWeight { parts.append(exercise.perHand ? "kg per hand" : "weight in kg") }
        switch exercise.kind {
        case .reps, .seconds: if exercise.bodyweight { parts.append("bodyweight") }
        case .rounds:         if exercise.target == nil { parts.append("rounds") }
        case .minutes:        if exercise.target == nil { parts.append("minutes") }
        }
        if exercise.perSide { parts.append("each side") }
        return parts.joined(separator: " · ")
    }

    private func setRow(_ e: Int, _ s: Int) -> some View {
        let exercise = draft.exercises[e]
        let set = exercise.sets[s]
        return HStack(spacing: 8) {
            Text("\(s + 1)")
                .font(.subheadline.bold())
                .foregroundStyle(ApexColor.textSecondary)
                .frame(width: 18)

            if exercise.takesWeight {
                step("minus") { draft.setWeight((set.weightKg ?? 0) - exercise.stepKg, exercise: e, set: s) }
                WeightField(value: set.weightKg) { draft.setWeight($0, exercise: e, set: s) }
                step("plus") { draft.setWeight((set.weightKg ?? 0) + exercise.stepKg, exercise: e, set: s) }
            }

            Spacer(minLength: 0)

            step("minus") { draft.exercises[e].sets[s].reps = max(set.reps - amountStep(exercise.kind), 0) }
            Text("\(set.reps)\(unit(exercise.kind))")
                .font(.subheadline.bold())
                .foregroundStyle(ApexColor.textPrimary)
                .frame(minWidth: 34)
            step("plus") { draft.exercises[e].sets[s].reps = set.reps + amountStep(exercise.kind) }

            Button {
                draft.exercises[e].sets[s].done.toggle()
                if draft.exercises[e].sets[s].done {
                    setsTicked += 1
                    startRest(after: exercise)
                }
            } label: {
                Image(systemName: set.done ? "checkmark.circle.fill" : "circle")
                    .font(.title)
                    .foregroundStyle(set.done ? ApexColor.success : ApexColor.textSecondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Set \(s + 1) done")
            .accessibilityAddTraits(set.done ? .isSelected : [])
        }
        .buttonStyle(.plain)
    }

    private func step(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "\(symbol).circle")
                .font(.title3)
                .foregroundStyle(ApexColor.accent)
                .frame(width: 30, height: 44)
        }
    }

    private func unit(_ kind: TrainingPlan.Kind) -> String {
        switch kind {
        case .reps, .rounds: return ""
        case .seconds:       return "s"
        case .minutes:       return "m"
        }
    }

    private func amountStep(_ kind: TrainingPlan.Kind) -> Int {
        switch kind {
        case .reps, .rounds:     return 1
        case .seconds, .minutes: return 5
        }
    }

    /// A rest follows every lifting set except the session's last.
    private func startRest(after exercise: DraftExercise) {
        guard exercise.kind == .reps || exercise.kind == .seconds, draft.doneSets < draft.totalSets else {
            rest(until: nil)
            return
        }
        rest(until: Date().addingTimeInterval(TimeInterval(exercise.restSeconds ?? 90)))
    }

    private func rest(until end: Date?) {
        let end = end.flatMap { $0 > Date() ? $0 : nil }
        restEndsAt = end
        if let end { RestAlert.schedule(at: end) } else { RestAlert.cancel() }
    }

    private func finish() {
        var finished = draft
        // The length runs to the last change, which `onChange` only stamps on the stored copy.
        finished.updatedAt = WorkoutDraftStore.load()?.updatedAt ?? Date()
        guard let session = finished.makeSession(in: context) else { return }
        recordEarlyStart(finished)
        if let profile = profiles.first {
            gamification.processWorkout(session, profile: profile, context: context)
        }
        try? context.save()
        close()
    }

    /// A session done on another day than planned ("Start early") counts as moved to that day.
    private func recordEarlyStart(_ finished: WorkoutDraft) {
        let origin = String(finished.planKey.prefix { $0 != "/" })
        let day = TrainingPlan.dayString(finished.startedAt)
        var changes = PlanChanges.load()
        guard let plan = TrainingPlan.bundled, day != (changes.moves[origin] ?? origin),
              plan.session(on: finished.startedAt, changes: changes) == nil else { return }
        changes.move(origin, to: day)
        changes.save()
    }

    private func close() {
        closed = true
        rest(until: nil)
        WorkoutDraftStore.clear()
        dismiss()
    }
}

/// A weight that can be typed, and follows the buttons beside it.
private struct WeightField: View {
    var value: Double?
    var onEdit: (Double?) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("kg", text: $text)
            .keyboardType(.decimalPad)
            .focused($focused)
            .multilineTextAlignment(.center)
            .font(.subheadline.bold())
            .foregroundStyle(ApexColor.textPrimary)
            .frame(width: 52, height: 34)
            .background(ApexColor.background)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onAppear { show(value) }
            .onChange(of: value) { _, new in if !focused { show(new) } }
            .onChange(of: text) { _, new in
                if focused { onEdit(Double(new.replacingOccurrences(of: ",", with: "."))) }
            }
            .onChange(of: focused) { _, isFocused in if !isFocused { show(value) } }
    }

    private func show(_ weight: Double?) {
        text = weight.map(SetLog.format) ?? ""
    }
}
