import SwiftUI
import SwiftData
import Charts

/// Every exercise you have logged, with how it is going.
struct LiftProgressView: View {
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workouts: [WorkoutSession]

    var body: some View {
        let lifts = LiftProgress.lifts(in: workouts)
        ScrollView {
            VStack(spacing: 12) {
                if lifts.isEmpty {
                    EmptyStateView(icon: "chart.line.uptrend.xyaxis", title: "Nothing Logged Yet",
                                   subtitle: "Finish a gym session and your lifts show up here")
                }
                ForEach(lifts) { lift in
                    NavigationLink(destination: LiftDetailView(lift: lift)) { row(lift) }
                        .buttonStyle(PressableStyle())
                }
            }
            .padding()
        }
        .background(ApexColor.background)
        .navigationTitle("Lifts and bests")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ lift: LiftProgress.Lift) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(lift.name)
                        .font(.headline)
                        .foregroundStyle(ApexColor.textPrimary)
                    if lift.isNewBest {
                        Label("New best", systemImage: "trophy.fill")
                            .font(.caption2.bold())
                            .foregroundStyle(ApexColor.warning)
                    }
                }
                Text("\(lift.latest.date.formatted(.dateTime.day().month())): \(lift.latest.log.summary)")
                    .font(.caption)
                    .foregroundStyle(ApexColor.textSecondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(ApexColor.textSecondary)
        }
        .apexCard()
    }
}

struct LiftDetailView: View {
    let lift: LiftProgress.Lift

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(lift.chartTitle).apexLabel()
                    Chart(lift.points, id: \.date) { point in
                        LineMark(x: .value("Day", point.date), y: .value(lift.chartTitle, lift.value(point)))
                            .foregroundStyle(ApexColor.accent)
                        PointMark(x: .value("Day", point.date), y: .value(lift.chartTitle, lift.value(point)))
                            .foregroundStyle(ApexColor.accent)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 180)
                    if lift.points.count == 1 {
                        Text("The line starts once you have done this twice.")
                            .font(.caption)
                            .foregroundStyle(ApexColor.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .apexCard()

                if !lift.records.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Personal bests").apexLabel()
                        ForEach(lift.records, id: \.label) { record in
                            HStack(alignment: .firstTextBaseline) {
                                Text(record.label)
                                    .foregroundStyle(ApexColor.textSecondary)
                                Spacer()
                                VStack(alignment: .trailing) {
                                    Text(record.value)
                                        .bold()
                                        .foregroundStyle(ApexColor.textPrimary)
                                    Text(record.date.formatted(.dateTime.day().month()))
                                        .font(.caption2)
                                        .foregroundStyle(ApexColor.textSecondary)
                                }
                            }
                            .font(.subheadline)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .apexCard()
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("History").apexLabel()
                    ForEach(lift.points.reversed(), id: \.date) { point in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(point.date.formatted(.dateTime.day().month()))
                                .bold()
                                .foregroundStyle(ApexColor.textPrimary)
                                .frame(width: 60, alignment: .leading)
                            Text(point.log.summary)
                                .foregroundStyle(ApexColor.textSecondary)
                        }
                        .font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .apexCard()
            }
            .padding()
        }
        .background(ApexColor.background)
        .navigationTitle(lift.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
