import SwiftUI
import SwiftData
import Charts

/// Body weight from Health and typed weigh-ins, with the plan's calorie check.
struct BodyWeightCard: View {
    var healthKit: HealthKitService
    @Query private var profiles: [UserProfile]
    @AppStorage(WeighInStore.key) private var typedData = Data()
    @AppStorage(WeighInStore.answeredKey) private var answeredAt = 0.0
    @State private var health: [WeightCheck.Reading] = []
    @State private var text = ""
    @FocusState private var typing: Bool

    private var readings: [WeightCheck.Reading] {
        WeightCheck.merge(health: health, typed: WeighInStore.decode(typedData))
    }

    private var typedKg: Double? {
        Double(text.replacingOccurrences(of: ",", with: ".")).flatMap { (30...300).contains($0) ? $0 : nil }
    }

    var body: some View {
        let readings = readings
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Body weight").apexLabel()
                Spacer()
                if let last = readings.last, let date = TrainingPlan.date(last.day) {
                    Text("\(SetLog.format(last.kg)) kg · \(date.formatted(.dateTime.day().month()))")
                        .font(.subheadline.bold())
                        .foregroundStyle(ApexColor.textPrimary)
                }
            }

            if readings.count > 1 {
                Chart(readings, id: \.day) { reading in
                    let date = TrainingPlan.date(reading.day) ?? Date()
                    LineMark(x: .value("Day", date), y: .value("kg", reading.kg))
                        .foregroundStyle(ApexColor.accent)
                    PointMark(x: .value("Day", date), y: .value("kg", reading.kg))
                        .foregroundStyle(ApexColor.accent)
                }
                // At least 1 kg of room each side, so a 100 g change doesn't look like a cliff.
                .chartYScale(domain: (readings.map(\.kg).min()! - 1)...(readings.map(\.kg).max()! + 1))
                .frame(height: 120)
            }

            HStack(spacing: 10) {
                TextField("Today's weight, kg", text: $text)
                    .keyboardType(.decimalPad)
                    .focused($typing)
                    .padding(10)
                    .background(ApexColor.cardBg2)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(ApexColor.textPrimary)
                Button("Save", action: save)
                    .font(.subheadline.bold())
                    .foregroundStyle(ApexColor.accent)
                    .disabled(typedKg == nil)
            }

            if let profile = profiles.first,
               let stall = WeightCheck.stall(readings, target: profile.customCalorieTarget,
                                             answered: answeredAt > 0 ? Date(timeIntervalSince1970: answeredAt) : nil) {
                suggestion(stall, profile: profile)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .apexCard()
        .task { health = await healthKit.fetchWeightHistory() }
    }

    private func suggestion(_ stall: WeightCheck.Stall, profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your weight has barely moved in \(stall.weeks) weeks (\(SetLog.format((stall.fromKg * 10).rounded() / 10)) to \(SetLog.format((stall.toKg * 10).rounded() / 10)) kg).")
                .font(.subheadline)
                .foregroundStyle(ApexColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Button("Lower target to \(stall.newCalories) kcal") {
                    profile.customCalorieTarget = stall.newCalories
                    answeredAt = Date().timeIntervalSince1970
                }
                .foregroundStyle(ApexColor.accent)
                Button("Keep it") { answeredAt = Date().timeIntervalSince1970 }
                    .foregroundStyle(ApexColor.textSecondary)
            }
            .font(.subheadline.bold())
            .buttonStyle(.borderless)
        }
    }

    private func save() {
        guard let kg = typedKg else { return }
        var typed = WeighInStore.decode(typedData)
        typed[TrainingPlan.dayString(Date())] = kg
        typedData = WeighInStore.encode(typed)
        text = ""
        typing = false
    }
}
