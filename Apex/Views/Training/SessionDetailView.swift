import SwiftUI

/// What was lifted in a saved gym session.
struct SessionDetailView: View {
    let session: WorkoutSession

    @State private var editing = false

    private var exercises: [GymExercise] { session.gymExercises.sorted { $0.order < $1.order } }

    private var watchLine: String {
        var parts = [session.durationFormatted]
        if session.averageHeartRate > 0 { parts.append("\(session.averageHeartRate) bpm average") }
        if session.caloriesBurned > 0 { parts.append("\(session.caloriesBurned) kcal") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if session.notes.isNotEmpty {
                    Text(session.notes)
                        .font(.subheadline)
                        .foregroundStyle(ApexColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if session.healthKitUUID != nil {
                    Label(watchLine, systemImage: "applewatch")
                        .font(.subheadline)
                        .foregroundStyle(ApexColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(exercises) { exercise in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(exercise.name)
                            .font(.headline)
                            .foregroundStyle(ApexColor.textPrimary)
                        if let log = exercise.setLog {
                            ForEach(log.sets.indices, id: \.self) { index in
                                Text("Set \(index + 1): \(log.line(log.sets[index]))")
                            }
                        } else {
                            Text("\(exercise.sets) × \(exercise.reps) · \(exercise.weightFormatted)")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(ApexColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .apexCard()
                }
            }
            .padding()
        }
        .background(ApexColor.background)
        .navigationTitle(session.date.formatted(.dateTime.weekday(.abbreviated).day().month()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Edit") { editing = true }
        }
        .sheet(isPresented: $editing) { EditSessionView(session: session) }
    }
}
