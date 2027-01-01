import SwiftUI

/// The meals the training plan suggests, for reference.
struct PlannedMealsCard: View {
    let meals: [TrainingPlan.Meal]
    var notes: [String] = []

    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(meals, id: \.name) { meal in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(meal.name) · \(meal.calories) kcal · \(meal.protein) g protein")
                            .font(.subheadline.bold())
                            .foregroundStyle(ApexColor.textPrimary)
                        Text(meal.food)
                            .font(.caption)
                            .foregroundStyle(ApexColor.textSecondary)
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
