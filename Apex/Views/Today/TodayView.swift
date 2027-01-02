import SwiftUI
import SwiftData

struct TodayView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workouts: [WorkoutSession]
    @Query(sort: \MealEntry.date, order: .reverse) private var meals: [MealEntry]
    @Query private var profiles: [UserProfile]
    @Query(filter: #Predicate<DailyPlan> { _ in true }, sort: \DailyPlan.date, order: .reverse)
    private var plans: [DailyPlan]
    @Query(sort: \MorningCheckIn.date, order: .reverse) private var checkIns: [MorningCheckIn]
    @Query(sort: \CoachMemory.createdAt, order: .reverse) private var memories: [CoachMemory]
    @Query private var scheduleEntries: [WorkoutScheduleEntry]
    @AppStorage(PlanChanges.key) private var changesData = Data()
    @AppStorage(SleepSetup.key) private var sleepData = Data()
    @Query(sort: \WeeklyReview.weekStart, order: .reverse) private var reviews: [WeeklyReview]

    var healthKit: HealthKitService
    var claude: ClaudeService
    var gamification: GamificationService
    var calendar: CalendarService
    var github: GitHubService
    var focusTimer: FocusTimerService
    var weightPicker: WeightPicker

    @State private var isGeneratingPlan = false
    @State private var detail: Detail?
    @State private var planError: String?
    @State private var showAchievement = false
    @State private var toastAchievement: Achievement?
    @State private var xpFloatOffset: CGFloat = 0
    @State private var xpFloatOpacity: Double = 0
    @State private var showingMemory = false
    @State private var showingFocus = false
    @State private var showingWholeDay = false
    /// A gym session is under way, or today's is still to do. Kept as state so the card stays while its log is open.
    @State private var trainingInProgress = false
    @State private var trainingOpen = false
    @State private var showingSetup = false
    /// Drive check-off haptics.
    @State private var planToggleCount = 0
    @State private var planCompletedCount = 0
    /// Info an automatic rebuild already failed for, so a broken key is not retried in a loop.
    @State private var autoRebuildFailedKey: String?
    @State private var autoRebuildError: String?

    private var profile: UserProfile? { profiles.first }
    private var todayPlan: DailyPlan? { plans.first(where: { $0.date.isToday }) }
    private var todayCheckIn: MorningCheckIn? { checkIns.first(where: { $0.date.isToday }) }
    private var todayMeals: [MealEntry] { meals.filter { $0.date.isToday } }
    private var totalCaloriesToday: Int { todayMeals.reduce(0) { $0 + $1.estimatedCalories } }

    /// Your info that applies today: goals, notes and today's scheduled sessions. The plan is rebuilt when it changes.
    private var planInputLines: [String] {
        let weekday = Calendar.current.component(.weekday, from: Date())
        let items = scheduleEntries
            .filter { $0.dayOfWeek == weekday && $0.isActive(on: Date()) }
            .map(\.planItem)
        // Moves, skips and a tournament change what is really on today.
        let types = PlanChanges.decode(changesData).adjust(items.map(\.type), on: Date(), plan: TrainingPlan.bundled)
        let added = types.filter { type in !items.contains { $0.type == type } }
        let schedule = items.filter { types.contains($0.type) }
            + added.map { PlanUpdateEngine.ScheduleItem(type: $0, startMinutes: nil) }
        return PlanUpdateEngine.inputLines(memories: memories.map(\.item), schedule: schedule)
            + sleepSetup.planLines(sleptHours: sleptHours)
            + (TrainingPlan.bundled.map { [$0.dayLine(on: Date(), changes: .decode(changesData),
                                                        gymAt: items.first { $0.type == .gym }?.startMinutes)] } ?? [])
    }
    private var sleepSetup: SleepSetup { SleepSetup.decode(sleepData) }
    private var sleptHours: Double { sleepSetup.sleptHours(health: healthKit.sleepHoursLast) }
    private var planInputKey: String { PlanUpdateEngine.key(planInputLines) }
    /// The weight the automatic food targets use, as on Nutrition.
    private var targetWeight: Double { WeighInStore.weight(health: healthKit.weight, typed: WeighInStore.load()) }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                ApexColor.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        if let notice = healthKit.healthNotice {
                            Text(notice)
                                .font(.caption)
                                .foregroundStyle(ApexColor.warning)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(ApexColor.warning.opacity(0.1))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .padding(.horizontal)
                        }

                        setupCard
                            .padding(.horizontal)

                        // One thing to do now, then the rest of the day. A late session keeps its Start, in one line.
                        if showsTraining || trainingOpen {
                            TrainingCard(gamification: gamification, claude: claude, healthKit: healthKit,
                                         weightPicker: weightPicker, onUpdate: refreshTraining, compact: !showsTraining)
                                .padding(.horizontal)
                        }

                        planCard
                            .padding(.horizontal)

                        HStack(spacing: 12) {
                            foodTile
                            bodyTile
                        }
                        .padding(.horizontal)

                        alsoToday
                            .padding(.horizontal)

                        Spacer(minLength: 32)
                    }
                    .padding(.top, 8)
                }

                // Achievement Toast
                if showAchievement, let achievement = toastAchievement {
                    VStack {
                        AchievementToast(achievement: achievement, isShowing: $showAchievement)
                            .padding(.horizontal)
                            .padding(.top, 8)
                        Spacer()
                    }
                    .zIndex(10)
                }

                // XP Float
                if xpFloatOpacity > 0 {
                    VStack {
                        Spacer()
                        Text("+\(gamification.xpAnimationAmount) XP")
                            .font(.title2.bold())
                            .foregroundStyle(ApexColor.warning)
                            .offset(y: xpFloatOffset)
                            .opacity(xpFloatOpacity)
                        Spacer()
                    }
                    .zIndex(9)
                    .allowsHitTesting(false)
                }
            }
            .navigationTitle("Today")
            .navigationBarTitleDisplayMode(.large)
            .sheet(item: $detail) { item in
                detailSheet(item)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sensoryFeedback(.impact(weight: .light), trigger: detail)
            .task(id: sleepSetup.needsSetup) {
                // Asked after setup, so the prompts don't cover it.
                guard !sleepSetup.needsSetup else { return }
                await healthKit.requestAuthorization()
                await calendar.requestAuthorization()
                await github.refresh()
                checkAchievementToast()
            }
            .onAppear {
                forgetExpiredNotes()
                refreshTraining()
                rebuildPlanIfInfoChanged()
            }
            .onChange(of: scenePhase) { _, phase in if phase == .active { refreshTraining() } }
            .onChange(of: planInputKey) { _, _ in rebuildPlanIfInfoChanged() }
            .onChange(of: healthKit.lastRefresh) { _, _ in rebuildPlanIfInfoChanged() }
            .sheet(isPresented: $showingSetup) { SleepGoalsSetupView() }
            .sheet(isPresented: $showingMemory) { CoachMemoryView() }
            .sheet(isPresented: $showingFocus) { focusSheet }
            .onChange(of: gamification.xpAnimationTick) { _, _ in
                animateXP()
            }
            .onChange(of: gamification.pendingAchievements.count) { _, count in
                if count > 0 { checkAchievementToast() }
            }
            .refreshable {
                await healthKit.fetchAllTodayData()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(destination: SettingsView(claude: claude, github: github, healthKit: healthKit, calendar: calendar)) {
                        Image(systemName: "gearshape.fill")
                            .foregroundStyle(ApexColor.textSecondary)
                    }
                    .accessibilityLabel("Settings")
                }
            }
        }
    }

    // MARK: - Subviews

    /// A reminder when setup was skipped, and once a month a check that the goals still hold.
    @ViewBuilder
    private var setupCard: some View {
        let goals = memories.filter { $0.kind == .goal }.map(\.text)
        if sleepSetup.schedule == nil && sleepSetup.skipped {
            VStack(alignment: .leading, spacing: 10) {
                Text("Your plan doesn't know your goals or sleep times yet.")
                    .font(.subheadline)
                    .foregroundStyle(ApexColor.textPrimary)
                Button("Add them") { showingSetup = true }
                    .font(.subheadline.bold())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .apexCard()
        } else if sleepSetup.goalsCheckDue() && !goals.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Still working toward these?")
                    .font(.subheadline.bold())
                    .foregroundStyle(ApexColor.textPrimary)
                Text(goals.joined(separator: "\n"))
                    .font(.subheadline)
                    .foregroundStyle(ApexColor.textSecondary)
                HStack(spacing: 24) {
                    Button("Yes") {
                        var setup = sleepSetup
                        setup.goalsConfirmedAt = Date()
                        sleepData = setup.encoded
                    }
                    Button("Change") { showingSetup = true }
                }
                .font(.subheadline.bold())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .apexCard()
        }
    }

    private var recoveryStatsSection: some View {
        ApexSectionCard(title: "Recovery", systemImage: "waveform.path.ecg", accentColor: ApexColor.accentCyan) {
            HStack(spacing: 12) {
                StatPill(
                    label: "Sleep",
                    value: String(format: "%.1fh", sleptHours),
                    color: sleepColor
                )
                StatPill(
                    label: "RHR",
                    value: "\(Int(healthKit.restingHeartRate)) bpm",
                    color: ApexColor.success
                )
                StatPill(
                    label: "HRV",
                    value: "\(Int(healthKit.hrv)) ms",
                    color: hrvColor
                )
                StatPill(
                    label: "Steps",
                    value: "\(healthKit.todaySteps.formatted())",
                    color: ApexColor.accentCyan
                )
            }
        }
    }

    // MARK: - Plan

    private var planBlocks: [PlanBlock] { todayPlan.map { PlanParser.blocks(from: $0.planText) } ?? [] }

    private func nextIndex(_ blocks: [PlanBlock], done: [Bool]) -> Int? {
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return PlanProgress.nextIndex(times: blocks.map(\.time), doneFlags: done,
                                      now: (now.hour ?? 0) * 60 + (now.minute ?? 0))
    }

    private var showsTraining: Bool {
        let blocks = planBlocks
        let done = Set(todayPlan?.doneKeys ?? [])
        let next = nextIndex(blocks, done: blocks.map { done.contains($0.key) }).map { blocks[$0] }
        return PlanProgress.showsTraining(inProgress: trainingInProgress, sessionOpen: trainingOpen, next: next)
    }

    private func refreshTraining() {
        trainingInProgress = WorkoutDraftStore.load() != nil
        let session = TrainingPlan.bundled?.session(on: Date(), changes: .load())
        trainingOpen = session.map { session in !workouts.contains { $0.planKey == session.key } } ?? false
    }

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "calendar.badge.clock").foregroundStyle(ApexColor.accent)
                    Text(showsTraining && todayPlan != nil ? "Also planned" : "Today's plan").apexLabel()
                }
                Spacer()
                let aiReady = claude.isConfigured
                Button {
                    Task { await generatePlan() }
                } label: {
                    Label(todayPlan == nil ? "Generate" : "Refresh", systemImage: "sparkles")
                        .font(.caption.bold())
                        .foregroundStyle(aiReady ? ApexColor.accent : ApexColor.textSecondary)
                }
                .buttonStyle(PressableStyle())
                .disabled(isGeneratingPlan || !aiReady)
            }

            if let error = planError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(ApexColor.warning)
            } else if isGeneratingPlan {
                HStack(spacing: 12) {
                    ProgressView().tint(ApexColor.accent)
                    Text("Building your day...")
                        .font(.subheadline)
                        .foregroundStyle(ApexColor.textSecondary)
                }
            } else if let plan = todayPlan {
                let blocks = PlanParser.blocks(from: plan.planText)
                if blocks.isEmpty {
                    Text(PlanParser.isRawData(plan.planText) ? "This plan didn't come through properly. Tap Refresh." : plan.planText)
                        .font(.subheadline)
                        .foregroundStyle(ApexColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    planContent(blocks, plan: plan)
                }
                if plan.adjustedFor.isNotEmpty {
                    Label("Adjusted for: \(plan.adjustedFor)", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ApexColor.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let autoRebuildError {
                    Label("Couldn't update the plan for your new info: \(autoRebuildError)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(ApexColor.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                emptyPlan
            }

            if claude.isConfigured {
                Button { showingMemory = true } label: {
                    HStack(spacing: 4) {
                        Text("Something changed? Tell Apex")
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ApexColor.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Add a goal, an injury or a change to your day. The plan updates itself.")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ApexColor.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .sensoryFeedback(.selection, trigger: planToggleCount)
        .sensoryFeedback(.success, trigger: planCompletedCount)
    }

    @ViewBuilder
    private func planContent(_ blocks: [PlanBlock], plan: DailyPlan) -> some View {
        let done = Set(plan.doneKeys)
        let doneFlags = blocks.map { done.contains($0.key) }
        let doneCount = doneFlags.filter { $0 }.count
        let nextIndex = self.nextIndex(blocks, done: doneFlags)
        let listed = showingWholeDay ? Array(blocks.indices) : PlanProgress.upcoming(doneFlags: doneFlags, next: nextIndex)

        if showsTraining {
            // The session card above already says what is next.
        } else if let nextIndex {
            let next = blocks[nextIndex]
            VStack(alignment: .leading, spacing: 6) {
                Text("NEXT UP")
                    .font(.caption2.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(next.accentColor)
                HStack(alignment: .lastTextBaseline) {
                    Text(next.time)
                        .apexDisplay(52)
                        .foregroundStyle(ApexColor.textPrimary)
                    Spacer()
                    Button { togglePlanItem(next, in: blocks, plan: plan) } label: {
                        Label("Done", systemImage: "checkmark")
                            .font(.subheadline.bold())
                            .foregroundStyle(ApexColor.onAccent)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(ApexColor.accent)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Mark \(next.activity) done")
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: next.iconName).foregroundStyle(next.accentColor)
                    Text(next.activity)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(ApexColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if doneCount < blocks.count {
            // Only earlier items are still open; Next up never goes back to them.
            let open = blocks.count - doneCount
            VStack(alignment: .leading, spacing: 6) {
                Text("NOTHING LEFT AHEAD")
                    .font(.caption2.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(ApexColor.textSecondary)
                Text("That's the day")
                    .apexDisplay(40)
                    .foregroundStyle(ApexColor.textPrimary)
                Text("\(open) earlier item\(open == 1 ? "" : "s") not checked off. Tap one below if you did it.")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ApexColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("ALL DONE")
                    .font(.caption2.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(ApexColor.success)
                Text("Plan complete")
                    .apexDisplay(40)
                    .foregroundStyle(ApexColor.textPrimary)
                Text("+\(plan.xpEarned) XP today\(planStreakText.map { " · \($0)" } ?? "")")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ApexColor.textSecondary)
            }
        }

        if !listed.isEmpty {
            VStack(spacing: 0) {
                ForEach(listed, id: \.self) { index in
                    planRow(blocks[index], done: doneFlags[index]) { togglePlanItem(blocks[index], in: blocks, plan: plan) }
                    if index != listed.last { Divider().overlay(ApexColor.cardBg2) }
                }
            }
        }

        if showingWholeDay || listed.count < blocks.count {
            Button(showingWholeDay ? "Show less" : "Show the whole day") {
                withAnimation(.easeInOut(duration: 0.2)) { showingWholeDay.toggle() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ApexColor.accent)
        }

        if doneCount < blocks.count {
            HStack(spacing: 6) {
                Image(systemName: "checklist.checked").foregroundStyle(ApexColor.success)
                Text("\(doneCount) of \(blocks.count) done · +\(plan.xpEarned) XP\(planStreakText.map { " · \($0)" } ?? "")")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(ApexColor.textSecondary)
        }
    }

    /// "3-day plan streak", or nil when there is none.
    private var planStreakText: String? {
        let streak = PlanProgress.liveStreak(current: profile?.planStreak ?? 0, lastCompleted: profile?.lastPlanCompletedDate)
        return streak > 0 ? "\(streak)-day plan streak" : nil
    }

    private func planRow(_ block: PlanBlock, done: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Text(block.time)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(ApexColor.textSecondary)
                    .frame(width: 48, alignment: .leading)
                Text(block.activity)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(done ? ApexColor.textSecondary : ApexColor.textPrimary)
                    .strikethrough(done, color: ApexColor.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(done ? ApexColor.success : ApexColor.textSecondary)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(block.time), \(block.activity)")
        .accessibilityValue(done ? "Done" : "Not done")
        .accessibilityHint(done ? "Tap to mark not done." : "Tap to mark done.")
    }

    private func togglePlanItem(_ block: PlanBlock, in blocks: [PlanBlock], plan: DailyPlan) {
        guard let profile else { return }
        let result = gamification.togglePlanItem(block.key, keys: blocks.map(\.key), plan: plan, profile: profile, context: context)
        try? context.save()
        planToggleCount += 1
        if result.completedNow { planCompletedCount += 1 }
    }

    private var emptyPlan: some View {
        VStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 32))
                .foregroundStyle(ApexColor.accent.opacity(0.4))
            let aiReady = claude.isConfigured
            Text(aiReady
                 ? "Generate a personalized plan for today."
                 : "Add an AI key in Settings to enable AI planning, or turn on Demo mode there to try it without one.")
                .font(.subheadline)
                .foregroundStyle(ApexColor.textSecondary)
                .multilineTextAlignment(.center)
            if aiReady {
                Button { Task { await generatePlan() } } label: {
                    Text("Generate plan")
                        .font(.subheadline.bold())
                        .foregroundStyle(ApexColor.onAccent)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(ApexColor.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(PressableStyle())
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Weekly review

    /// Sunday evening and Monday, until that week's review has been written.
    private var showWeeklyReviewBanner: Bool {
        guard WeeklyReviewEngine.isReviewTime() else { return false }
        let weekStart = WeeklyReviewEngine.reviewWeekStart()
        return !reviews.contains { Calendar.current.isDate($0.weekStart, inSameDayAs: weekStart) }
    }

    // MARK: - Food and body

    private var foodTile: some View {
        let target = NutritionTargets.calories(weightKg: targetWeight, custom: profile?.customCalorieTarget ?? 0,
                                               losingFat: NutritionTargets.wantsFatLoss(memories.map(\.item)))
        let left = target - totalCaloriesToday
        return tile(.nutrition, title: "Food", systemImage: "fork.knife",
                    value: target > 0 ? abs(left).formatted() : totalCaloriesToday.formatted(),
                    caption: target > 0 ? (left >= 0 ? "kcal left" : "kcal over") : "kcal today")
    }

    private var bodyTile: some View {
        tile(.body, title: "Sleep", systemImage: "bed.double.fill",
             value: sleptHours > 0 ? String(format: "%.1f", sleptHours) : "–",
             caption: sleptHours > 0 ? "hours last night" : "No sleep data")
    }

    private func tile(_ item: Detail, title: String, systemImage: String, value: String, caption: String) -> some View {
        Button { detail = item } label: {
            ApexTile(title: title, systemImage: systemImage) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(value)
                        .apexDisplay(40)
                        .foregroundStyle(ApexColor.textPrimary)
                    Text(caption)
                        .font(.subheadline)
                        .foregroundStyle(ApexColor.textSecondary)
                }
            }
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: - Also today

    private var alsoToday: some View {
        VStack(spacing: 0) {
            if showWeeklyReviewBanner {
                NavigationLink(destination: WeeklyReviewView(claude: claude, healthKit: healthKit)) {
                    ApexRow(title: "Your week in review", systemImage: "calendar.badge.checkmark", value: "Ready")
                }
                Divider().overlay(ApexColor.cardBg2)
            }
            if let event = nextEvent {
                Button { detail = .calendar } label: {
                    ApexRow(title: event.title, systemImage: "calendar",
                            value: event.isAllDay ? "All day" : event.startTime.shortTime)
                }
                Divider().overlay(ApexColor.cardBg2)
            }
            Button { showingFocus = true } label: {
                ApexRow(title: "Focus timer", systemImage: "timer",
                        value: focusTimer.isRunning ? focusTimer.elapsedFormatted : "")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(ApexColor.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var focusSheet: some View {
        NavigationStack {
            ScrollView { FocusTimerCard(focusTimer: focusTimer).padding() }
                .background(ApexColor.background)
                .navigationTitle("Focus timer")
                .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var nextEvent: CalendarEvent? {
        calendar.todayEvents.first(where: { $0.endTime > Date() }) ?? calendar.todayEvents.first
    }

    // MARK: - Detail sheets

    private enum Detail: String, Identifiable {
        case body, nutrition, calendar
        var id: String { rawValue }
        var title: String {
            switch self {
            case .body:      return "Sleep and recovery"
            case .nutrition: return "Food"
            case .calendar:  return "Calendar"
            }
        }
    }

    private func detailSheet(_ item: Detail) -> some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    switch item {
                    case .body:
                        recoveryStatsSection
                        ApexSectionCard(title: "Activity", systemImage: "circle.circle.fill", accentColor: ApexColor.danger) {
                            ActivityRingsView(
                                moveProgress: healthKit.moveProgress,
                                exerciseProgress: healthKit.exerciseProgress,
                                standProgress: healthKit.standProgress,
                                moveCalories: healthKit.todayActiveCalories,
                                exerciseMinutes: healthKit.todayExerciseMinutes,
                                standHours: healthKit.todayStandHours
                            )
                        }
                    case .nutrition:
                        if todayMeals.isEmpty { emptyDetail("No meals logged today.") } else { nutritionSummarySection }
                    case .calendar:
                        if calendar.todayEvents.isEmpty { emptyDetail("No events today.") } else { calendarSection }
                    }
                }
                .padding()
            }
            .background(ApexColor.background)
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func emptyDetail(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(ApexColor.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
    }

    private var calendarSection: some View {
        ApexSectionCard(title: "Calendar", systemImage: "calendar", accentColor: .orange) {
            VStack(spacing: 10) {
                ForEach(calendar.todayEvents.prefix(5)) { event in
                    HStack(spacing: 10) {
                        Rectangle()
                            .fill(Color.orange.opacity(0.8))
                            .frame(width: 3)
                            .clipShape(Capsule())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.title)
                                .font(.subheadline.bold())
                                .foregroundStyle(ApexColor.textPrimary)
                                .lineLimit(1)
                            Text(event.timeRange)
                                .font(.caption)
                                .foregroundStyle(ApexColor.textSecondary)
                        }
                        Spacer()
                        if event.durationMinutes > 0 && !event.isAllDay {
                            Text("\(event.durationMinutes)m")
                                .font(.caption.bold())
                                .foregroundStyle(ApexColor.textSecondary)
                        }
                    }
                }
            }
        }
    }

    private var nutritionSummarySection: some View {
        ApexSectionCard(title: "Nutrition", systemImage: "fork.knife", accentColor: ApexColor.success) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(totalCaloriesToday) kcal")
                        .font(.title2.bold())
                        .foregroundStyle(ApexColor.success)
                    Text("\(todayMeals.count) meal\(todayMeals.count == 1 ? "" : "s") logged")
                        .font(.caption)
                        .foregroundStyle(ApexColor.textSecondary)
                }
                Spacer()
                macroSummary
            }
        }
    }

    private var macroSummary: some View {
        let totalProtein = todayMeals.reduce(0.0) { $0 + $1.proteinGrams }
        let totalCarbs   = todayMeals.reduce(0.0) { $0 + $1.carbsGrams }
        let totalFat     = todayMeals.reduce(0.0) { $0 + $1.fatGrams }
        return HStack(spacing: 8) {
            macroChip(label: "P", value: Int(totalProtein), color: ApexColor.accent)
            macroChip(label: "C", value: Int(totalCarbs),   color: ApexColor.accentCyan)
            macroChip(label: "F", value: Int(totalFat),     color: ApexColor.warning)
        }
    }

    private func macroChip(label: String, value: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)g")
                .font(.caption.bold())
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(ApexColor.textSecondary)
        }
    }

    // MARK: - Colors

    private var sleepColor: Color {
        switch sleptHours {
        case 7...: return ApexColor.success
        case 6..<7: return ApexColor.warning
        default:   return ApexColor.danger
        }
    }

    private var hrvColor: Color {
        healthKit.hrv > 50 ? ApexColor.success : healthKit.hrv > 30 ? ApexColor.warning : ApexColor.danger
    }

    // MARK: - Actions

    /// Rebuilds today's plan when it was made from different info than you have now. The plan is never edited by hand.
    private func rebuildPlanIfInfoChanged() {
        // Until Health has loaded, last night looks empty and would rebuild the plan twice.
        guard healthKit.lastRefresh != nil || healthKit.healthNotice != nil else { return }
        let key = planInputKey
        guard PlanUpdateEngine.needsRebuild(planKey: todayPlan?.infoKeys, currentKey: key,
                                            aiReady: claude.isConfigured, isGenerating: isGeneratingPlan,
                                            lastFailedKey: autoRebuildFailedKey) else { return }
        Task { await generatePlan(automatic: true) }
    }

    /// One-day and temporary notes go away by themselves once their last day has passed.
    private func forgetExpiredNotes() {
        let expired = memories.filter { $0.item.isExpired() }
        guard !expired.isEmpty else { return }
        for memory in expired { context.delete(memory) }
        try? context.save()
    }

    private func generatePlan(automatic: Bool = false) async {
        guard !isGeneratingPlan else { return }
        if !automatic { planError = nil }
        isGeneratingPlan = true
        let lines = planInputLines
        let key = PlanUpdateEngine.key(lines)
        let previousText = todayPlan?.planText ?? ""
        let previousKey = todayPlan?.infoKeys ?? ""
        do {
            let ctx = ApexContext(
                userName: profile?.name ?? "Athlete",
                sleepHours: sleptHours,
                restingHR: healthKit.restingHeartRate,
                hrv: healthKit.hrv,
                todayActiveCalories: healthKit.todayActiveCalories,
                exerciseMinutes: healthKit.todayExerciseMinutes,
                steps: healthKit.todaySteps,
                vo2Max: healthKit.vo2Max,
                weight: WeighInStore.latest() ?? healthKit.weight,
                respiratoryRate: healthKit.respiratoryRate,
                mindfulMinutes: healthKit.mindfulMinutes,
                weeklyAvgSleep: healthKit.weeklyAvgSleep,
                weeklyAvgHRV: healthKit.weeklyAvgHRV,
                weeklyAvgActiveCalories: healthKit.weeklyAvgActiveCalories,
                weeklyWorkoutCount: healthKit.weeklyWorkoutCount,
                energyLevel: todayCheckIn?.energyLevel ?? 0,
                recoveryRating: todayCheckIn?.recoveryRating ?? "Moderate",
                sleepScore: sleptHours > 0 ? todayCheckIn?.sleepScore ?? 0 : 0,
                sleepSchedule: sleepSetup.schedule,
                focusProjects: todayCheckIn?.focusProjectNames ?? [],
                customNote: todayCheckIn?.customFocusNote ?? "",
                recentWorkoutTypes: Array(workouts.prefix(7).map { $0.type.rawValue }),
                liftLines: LiftProgress.coachLines(workouts),
                todayMealCalories: totalCaloriesToday,
                todayMeals: todayMeals.count,
                calorieTarget: NutritionTargets.calories(weightKg: targetWeight, custom: profile?.customCalorieTarget ?? 0,
                                                         losingFat: NutritionTargets.wantsFatLoss(memories.map(\.item))),
                proteinTarget: NutritionTargets.protein(weightKg: targetWeight, custom: profile?.customProteinTarget ?? 0),
                calendarEvents: calendar.todayEvents.map { $0.summary },
                githubCommitsToday: github.todayCommits,
                githubActiveRepos: github.activeRepos,
                planInfo: PlanUpdateEngine.promptSection(lines: lines, previousPlan: automatic ? previousText : "")
            )
            let planText = try await claude.generateDailyPlan(context: ctx)
            let adjusted = automatic ? PlanUpdateEngine.adjustmentSummary(oldKey: previousKey, newKey: key) : ""
            // Items you already checked off stay checked if the new plan still has them; XP is settled to match.
            let newKeys = PlanParser.blocks(from: planText).map(\.key)
            // An unreadable reply must not replace the plan you have.
            if newKeys.isEmpty && PlanParser.isRawData(planText) { throw ClaudeError.parseError }
            let carried = PlanProgress.carryOver(done: todayPlan?.doneKeys ?? [], previousXP: todayPlan?.xpEarned ?? 0,
                                                 newKeys: newKeys)
            // Delete stale plans for today, then insert fresh
            for old in plans.filter({ $0.date.isToday }) { context.delete(old) }
            let fresh = DailyPlan(date: Date(), planText: planText, infoKeys: key, adjustedFor: adjusted)
            fresh.doneKeys = carried.done
            fresh.xpEarned = carried.planXP
            fresh.isCompleted = carried.planXP > 0 && carried.done.count == Set(newKeys).count
            context.insert(fresh)
            if let profile, carried.xpChange != 0 { gamification.settleXP(carried.xpChange, profile: profile) }
            try? context.save()
            autoRebuildFailedKey = nil
            autoRebuildError = nil
        } catch {
            if automatic {
                // Keep the current plan on screen and say why it wasn't updated.
                autoRebuildFailedKey = key
                autoRebuildError = error.localizedDescription
            } else {
                planError = error.localizedDescription
            }
        }
        isGeneratingPlan = false
        // Info may have changed again while this plan was being built.
        rebuildPlanIfInfoChanged()
    }

    private func checkAchievementToast() {
        guard let achievement = gamification.popNextAchievement() else { return }
        toastAchievement = achievement
        withAnimation(.spring()) { showAchievement = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            withAnimation { showAchievement = false }
        }
    }

    private func animateXP() {
        xpFloatOffset = 0
        xpFloatOpacity = 1
        withAnimation(.easeOut(duration: 1.2)) {
            xpFloatOffset = -80
            xpFloatOpacity = 0
        }
    }
}

private extension PlanBlock {
    var accentColor: Color {
        switch category {
        case "morning":   return .orange
        case "workout":   return ApexColor.accent
        case "nutrition": return ApexColor.success
        case "focus":     return ApexColor.accentCyan
        case "evening":   return .purple
        default:          return ApexColor.textSecondary
        }
    }
}
