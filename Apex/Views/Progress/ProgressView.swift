import SwiftUI
import SwiftData

struct ApexProgressView: View {
    @Query private var profiles: [UserProfile]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workouts: [WorkoutSession]
    @Query(sort: \MealEntry.date, order: .reverse) private var meals: [MealEntry]
    @Query private var achievements: [Achievement]
    @Query(sort: \WeeklyReview.weekStart, order: .reverse) private var reviews: [WeeklyReview]

    var claude: ClaudeService
    var healthKit: HealthKitService

    private var profile: UserProfile? { profiles.first }
    private var unlockedCount: Int { achievements.filter(\.isUnlocked).count }

    var body: some View {
        NavigationStack {
            ZStack {
                ApexColor.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        consistencyCard

                        group("Training") {
                            weeklyReviewLink
                            divider
                            liftsLink
                            divider
                            NavigationLink(destination: MuscleHeatmapView()) {
                                ApexRow(title: "Muscles worked", systemImage: "figure.arms.open")
                            }
                            if workouts.contains(where: { $0.type == .tennis }) {
                                divider
                                tennisTrendsLink
                            }
                        }

                        BodyWeightCard(healthKit: healthKit)

                        group("Level") {
                            NavigationLink(destination: LevelView()) {
                                ApexRow(title: "Level \(profile?.level ?? 1)", systemImage: "star.fill",
                                        value: "\((profile?.xpPoints ?? 0).formatted()) XP", color: ApexColor.warning)
                            }
                            divider
                            NavigationLink(destination: AchievementsView()) {
                                ApexRow(title: "Achievements", systemImage: "trophy.fill",
                                        value: "\(unlockedCount) of \(achievements.count)", color: ApexColor.warning)
                            }
                        }

                        Spacer(minLength: 32)
                    }
                    .padding(.horizontal)
                    .padding(.top, 8)
                }
            }
            .navigationTitle("Progress")
        }
    }

    // MARK: - Consistency

    private var consistencyCard: some View {
        let days = ActiveDays.lastDays(14, dates: workouts.map(\.date) + meals.map(\.date))
        let activeCount = days.filter(\.active).count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Last 14 days").apexLabel()
                Spacer()
                Text("\(activeCount) active")
                    .font(.caption.bold())
                    .foregroundStyle(ApexColor.textSecondary)
            }
            HStack(spacing: 5) {
                ForEach(days, id: \.day) { item in
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(item.active ? ApexColor.accent : ApexColor.cardBg2)
                        .frame(height: 30)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(item.day.isToday ? ApexColor.textPrimary.opacity(0.6) : Color.clear, lineWidth: 1.5)
                        )
                        .accessibilityLabel("\(item.day.mediumDate), \(item.active ? "active" : "nothing logged")")
                }
            }
            Text("Workouts \(streakText(profile?.workoutStreak ?? 0)), meals \(streakText(profile?.mealStreak ?? 0))")
                .font(.subheadline)
                .foregroundStyle(ApexColor.textSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ApexColor.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func streakText(_ days: Int) -> String { "\(days) day\(days == 1 ? "" : "s") in a row" }

    // MARK: - Groups

    private func group<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).apexLabel().padding(.top, 12)
            rows()
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ApexColor.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var divider: some View { Divider().overlay(ApexColor.cardBg2) }

    private var weeklyReviewLink: some View {
        let weekStart = WeeklyReviewEngine.reviewWeekStart()
        let written = reviews.contains { Calendar.current.isDate($0.weekStart, inSameDayAs: weekStart) }
        let thisWeek = WeeklyReviewEngine.mondayCalendar().isDate(weekStart, equalTo: Date(), toGranularity: .weekOfYear)
        return NavigationLink(destination: WeeklyReviewView(claude: claude, healthKit: healthKit)) {
            ApexRow(title: "Weekly review", systemImage: "calendar.badge.checkmark",
                    value: written ? "Coach's review ready" : (thisWeek ? "This week" : "Last week"))
        }
    }

    private var liftsLink: some View {
        let lifts = LiftProgress.lifts(in: workouts)
        let bests = lifts.filter(\.isNewBest).count
        return NavigationLink(destination: LiftProgressView()) {
            ApexRow(title: "Lifts and bests", systemImage: "chart.line.uptrend.xyaxis",
                    value: bests > 0 ? "\(bests) new best\(bests == 1 ? "" : "s")"
                         : lifts.isEmpty ? "None yet" : "\(lifts.count) exercise\(lifts.count == 1 ? "" : "s")")
        }
    }

    private var tennisTrendsLink: some View {
        let tennis = workouts.filter { $0.type == .tennis }.map { TennisTrends.Entry($0) }
        let thisWeek = TennisTrends.weeks(tennis, count: 1).first
        return NavigationLink(destination: TennisTrendsView()) {
            ApexRow(title: "Tennis trends", systemImage: "figure.tennis",
                    value: "\(thisWeek?.sessions ?? 0) this week", color: ApexColor.tennis)
        }
    }
}
