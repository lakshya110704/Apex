import SwiftUI
import SwiftData

/// Asks for your goals and usual sleep times before Apex plans a day. Shown once at first launch,
/// and from Today or Settings to change the answers.
struct SleepGoalsSetupView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CoachMemory.createdAt) private var memories: [CoachMemory]

    @State private var times = SleepSchedule()
    @State private var picked: Set<String> = []
    @State private var otherGoal = ""

    static let suggestions = ["Get stronger", "Lose fat", "Play better tennis", "Sleep better", "Focus on study or work"]

    private var goals: [CoachMemory] { memories.filter { $0.kind == .goal } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(goals) { Text($0.text) }
                        .onDelete { offsets in offsets.map { goals[$0] }.forEach(context.delete) }
                    ForEach(Self.suggestions.filter { !saved($0) }, id: \.self) { goal in
                        Button {
                            picked.formSymmetricDifference([goal])
                        } label: {
                            HStack {
                                Text(goal).foregroundStyle(ApexColor.textPrimary)
                                Spacer()
                                Image(systemName: picked.contains(goal) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(ApexColor.accent)
                            }
                        }
                        .accessibilityAddTraits(picked.contains(goal) ? .isSelected : [])
                    }
                    TextField("Something else", text: $otherGoal, axis: .vertical)
                } header: {
                    Text("What are you working toward?")
                } footer: {
                    Text("Swipe a saved goal to remove it.")
                }

                Section("Weekdays") {
                    time("Wake up", $times.weekdayWake)
                    time("In bed by", $times.weekdayBed)
                }
                Section {
                    time("Wake up", $times.weekendWake)
                    time("In bed by", $times.weekendBed)
                } header: {
                    Text("Weekends")
                } footer: {
                    Text("Friday and Saturday nights. Your plan stays between these times. They go to your AI provider with plan requests.")
                }
            }
            .navigationTitle("Sleep and goals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SleepSetup.load().schedule == nil ? "Skip" : "Cancel") { skip() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
        }
        .interactiveDismissDisabled()
        .onAppear { times = SleepSetup.load().schedule ?? SleepSchedule() }
    }

    private func saved(_ goal: String) -> Bool {
        goals.contains { $0.text.caseInsensitiveCompare(goal) == .orderedSame }
    }

    private func time(_ label: String, _ minutes: Binding<Int>) -> some View {
        DatePicker(label, selection: minutes.asTimeOfDay, displayedComponents: .hourAndMinute)
    }

    private func skip() {
        var setup = SleepSetup.load()
        setup.skipped = true
        setup.save()
        dismiss()
    }

    private func save() {
        let typed = otherGoal.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = Self.suggestions.filter(picked.contains) + (typed.isEmpty ? [] : [typed])
        for goal in new where !saved(goal) {
            context.insert(CoachMemory(kind: .goal, text: goal, addedByCoach: false))
        }
        try? context.save()
        var setup = SleepSetup.load()
        setup.schedule = times
        setup.skipped = false
        setup.goalsConfirmedAt = Date()
        setup.save()
        dismiss()
    }
}

extension Binding where Value == Int {
    /// Minutes from midnight shown as a time in a `DatePicker`.
    var asTimeOfDay: Binding<Date> {
        Binding<Date>(
            get: {
                Calendar.current.date(bySettingHour: wrappedValue / 60, minute: wrappedValue % 60, second: 0, of: Date()) ?? Date()
            },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}
