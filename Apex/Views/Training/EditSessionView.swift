import SwiftUI
import SwiftData

/// Correcting a saved gym session. Nothing changes until Save, and XP and streaks stay as they were.
struct EditSessionView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let session: WorkoutSession
    @State private var rows: [Row]

    struct Row: Identifiable {
        let id: PersistentIdentifier
        let exercise: GymExercise
        /// Nil for an exercise logged as one line.
        var log: SetLog?
        var sets: Int
        var reps: Int
        var weightKg: Double
    }

    init(session: WorkoutSession) {
        self.session = session
        _rows = State(initialValue: session.gymExercises.sorted { $0.order < $1.order }.map {
            Row(id: $0.persistentModelID, exercise: $0, log: $0.setLog,
                sets: $0.sets, reps: $0.reps, weightKg: $0.weightKg)
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                ForEach($rows) { $row in
                    Section(row.exercise.name) {
                        if let log = row.log {
                            ForEach(log.sets.indices, id: \.self) { index in
                                setRow($row, index)
                            }
                            if log.sets.contains(where: { ($0.weightKg ?? 0) > 0 }) {
                                Picker("Felt", selection: Binding(get: { row.log?.effort }, set: { row.log?.effort = $0 })) {
                                    Text("Not set").tag(SetLog.Effort?.none)
                                    ForEach(SetLog.Effort.allCases, id: \.self) {
                                        Text($0.rawValue.capitalized).tag(Optional($0))
                                    }
                                }
                            }
                            Button("Add set") {
                                if let last = row.log?.sets.last { row.log?.sets.append(last) }
                            }
                            if log.sets.count > 1 {
                                Button("Remove last set", role: .destructive) { row.log?.sets.removeLast() }
                            }
                        } else {
                            Stepper("\(row.sets) sets", value: $row.sets, in: 1...20)
                            Stepper("\(row.reps) reps", value: $row.reps, in: 0...200)
                            weightRow($row.weightKg)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Edit session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
        }
    }

    @ViewBuilder
    private func setRow(_ row: Binding<Row>, _ index: Int) -> some View {
        if let log = row.wrappedValue.log, log.sets.indices.contains(index) {
            let item = Binding<SetLog.Item>(
                get: { row.wrappedValue.log.flatMap { $0.sets.indices.contains(index) ? $0.sets[index] : nil } ?? log.sets[index] },
                set: { if row.wrappedValue.log?.sets.indices.contains(index) == true { row.wrappedValue.log?.sets[index] = $0 } })
            Stepper("Set \(index + 1): \(log.line(log.sets[index]))", value: item.reps, in: 0...200)
            if log.kind == .reps || log.kind == .seconds {
                weightRow(Binding(get: { item.wrappedValue.weightKg ?? 0 },
                                  set: { item.wrappedValue.weightKg = $0 > 0 ? $0 : nil }))
            }
        }
    }

    private func weightRow(_ weight: Binding<Double>) -> some View {
        HStack {
            Text("kg")
            TextField("kg", value: weight, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        }
    }

    private func save() {
        for row in rows {
            if let log = row.log {
                row.exercise.update(log: log)
            } else {
                row.exercise.sets = row.sets
                row.exercise.reps = row.reps
                row.exercise.weightKg = max(row.weightKg, 0)
            }
        }
        try? context.save()
        dismiss()
    }
}
