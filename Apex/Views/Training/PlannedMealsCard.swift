import SwiftUI

/// The meals the training plan suggests, each logged for today with one tap.
struct PlannedMealsCard: View {
    let meals: [TrainingPlan.Meal]
    var notes: [String] = []
    var logged: [MealEntry] = []
    let log: (TrainingPlan.Meal) -> Void

    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(meals, id: \.name) { meal in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(meal.name) · \(meal.calories) kcal · \(meal.protein) g protein")
                                .font(.subheadline.bold())
                                .foregroundStyle(ApexColor.textPrimary)
                            Text(meal.food)
                                .font(.caption)
                                .foregroundStyle(ApexColor.textSecondary)
                        }
                        Spacer(minLength: 0)
                        if meal.isLogged(in: logged) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title2)
                                .foregroundStyle(ApexColor.success)
                                .accessibilityLabel("\(meal.name) logged today")
                        } else {
                            Button { log(meal) } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(ApexColor.accent)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Log \(meal.name)")
                        }
                    }
                }
                ForEach(notes, id: \.self) {
                    Text($0).font(.caption).foregroundStyle(ApexColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        } label: {
            Text("Planned meals").apexLabel()
        }
        .tint(ApexColor.accent)
        .apexCard()
    }
}
