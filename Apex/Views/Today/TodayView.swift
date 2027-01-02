import SwiftUI
import SwiftData

struct TodayView: View {
    @Environment(\.modelContext) private var context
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
    @Binding var selectedTab: Int

    @State private var isGeneratingPlan = false
    @State private var detail: Detail?
    @State private var planError: String?
    @State private var showAchievement = false
    @State private var toastAchievement: Achievement?
    @State private var xpFloatOffset: CGFloat = 0
    @State private var xpFloatOpacity: Double = 0
    @State private var showingMemory = false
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
    private var todayWorkouts: [WorkoutSession] { workouts.filter { $0.date.isToday } }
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
                    VStack(spacing: 20) {
                        // Header
                        headerSection
                            .padding(.horizontal)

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

                        // The day at a glance: what is next, then what you can do about it
                        planHero
                            .padding(.horizontal)

                        TrainingCard(gamification: gamification, claude: claude, healthKit: healthKit, weightPicker: weightPicker)
                            .padding(.horizontal)

                        if showWeeklyReviewBanner {
                            weeklyReviewBanner
                                .padding(.horizontal)
                        }

                        quickActions
                            .padding(.horizontal)

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            activityTile
                            recoveryTile
                            nutritionTile
                            workoutsTile
                        }
                        .padding(.horizontal)

                        FocusTimerCard(focusTimer: focusTimer)
                            .padding(.horizontal)

                        if nextEvent != nil {
                            calendarTile
                                .padding(.horizontal)
                        }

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
                rebuildPlanIfInfoChanged()
            }
            .onChange(of: planInputKey) { _, _ in rebuildPlanIfInfoChanged() }
            .onChange(of: healthKit.lastRefresh) { _, _ in rebuildPlanIfInfoChanged() }
            .sheet(isPresented: $showingSetup) { SleepGoalsSetupView() }
            .sheet(isPresented: $showingMemory) { CoachMemoryView() }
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
                    NavigationLink(destination: SettingsView(claude: claude, gamification: gamification, github: github)) {
                        Image(systemName: "gearshape.fill")
                            .foregroundStyle(ApexColor.textSecondary)
                    }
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

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(greetingText)
                    .font(.title3)
                    .foregroundStyle(ApexColor.textSecondary)
                Text(profile?.name.isEmpty == false ? profile!.name : "Athlete")
                    .font(.largeTitle.bold())
                    .foregroundStyle(ApexColor.textPrimary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("Lvl \(profile?.level ?? 1)")
                    .font(.headline.bold())
                    .foregroundStyle(ApexColor.accent)
                Text("\(profile?.xpPoints ?? 0) XP")
                    .font(.caption)
                    .foregroundStyle(ApexColor.textSecondary)
            }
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

    // MARK: - Plan hero

    private var planHero: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "calendar.badge.clock").foregroundStyle(ApexColor.accent)
                    Text("Today's plan").apexLabel()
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
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let nowMinutes = (now.hour ?? 0) * 60 + (now.minute ?? 0)
        let done = Set(plan.doneKeys)
        let doneFlags = blocks.map { done.contains($0.key) }
        let doneCount = doneFlags.filter { $0 }.count
        let nextIndex = PlanProgress.nextIndex(times: blocks.map(\.time), doneFlags: doneFlags, now: nowMinutes)

        if let nextIndex {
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

        let scrollTarget = blocks[nextIndex ?? max(blocks.count - 1, 0)].id
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                        Button { togglePlanItem(block, in: blocks, plan: plan) } label: {
                            planChip(block, state: chipState(index: index, next: nextIndex, done: doneFlags[index]))
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel("\(block.time), \(block.activity)")
                        .accessibilityValue(doneFlags[index] ? "Done" : "Not done")
                        .accessibilityHint(doneFlags[index] ? "Tap to mark not done." : "Tap to mark done.")
                        .id(block.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .onAppear { proxy.scrollTo(scrollTarget, anchor: .leading) }
        }
        .padding(.horizontal, -18)
        .contentMargins(.horizontal, 18, for: .scrollContent)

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

    private enum ChipState { case done, past, next, later }

    private func chipState(index: Int, next: Int?, done: Bool) -> ChipState {
        if done { return .done }
        guard let next else { return .past }
        return index == next ? .next : (index < next ? .past : .later)
    }

    private func planChip(_ block: PlanBlock, state: ChipState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(block.time)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(ApexColor.textSecondary)
                Spacer()
                Image(systemName: state == .done ? "checkmark.circle.fill" : block.iconName)
                    .font(.caption)
                    .foregroundStyle(state == .done ? ApexColor.success : block.accentColor)
            }
            Text(block.activity)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(state == .done ? ApexColor.textSecondary : ApexColor.textPrimary)
                .strikethrough(state == .done, color: ApexColor.textSecondary)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 148, height: 96, alignment: .topLeading)
        .background(state == .next ? block.accentColor.opacity(0.14) : ApexColor.cardBg2)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(state == .next ? block.accentColor.opacity(0.6) : Color.clear, lineWidth: 1.5)
        )
        .opacity(state == .past ? 0.6 : (state == .done ? 0.75 : 1))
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

    private var weeklyReviewBanner: some View {
        NavigationLink(destination: WeeklyReviewView(claude: claude, healthKit: healthKit)) {
            HStack(spacing: 14) {
                Image(systemName: "calendar.badge.checkmark")
                    .font(.title2)
                    .foregroundStyle(ApexColor.accent)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your week in review").apexLabel()
                    Text("See how the week went and adjust next week")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ApexColor.textPrimary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(ApexColor.textSecondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ApexColor.accent.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: - Quick actions

    private var quickActions: some View {
        HStack(spacing: 10) {
            quickAction("Log workout", systemImage: "dumbbell.fill", tab: 1)
            quickAction("Snap a meal", systemImage: "camera.fill", tab: 2)
            quickAction("Ask coach", systemImage: "brain.head.profile", tab: 4)
        }
    }

    private func quickAction(_ title: String, systemImage: String, tab: Int) -> some View {
        Button { selectedTab = tab } label: {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(ApexColor.accent)
                    .frame(height: 26)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ApexColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 84)
            .background(ApexColor.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: - Tiles

    private func tile<Content: View>(_ item: Detail, title: String, systemImage: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        Button { detail = item } label: {
            ApexTile(title: title, systemImage: systemImage, content: content)
        }
        .buttonStyle(PressableStyle())
    }

    private var activityTile: some View {
        tile(.activity, title: "Activity", systemImage: "circle.circle.fill") {
            HStack(spacing: 14) {
                ZStack {
                    RingView(progress: healthKit.moveProgress, color: ApexColor.danger, lineWidth: 7, size: 66)
                    RingView(progress: healthKit.exerciseProgress, color: ApexColor.success, lineWidth: 7, size: 48)
                    RingView(progress: healthKit.standProgress, color: ApexColor.accent, lineWidth: 7, size: 30)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Int(healthKit.todayActiveCalories))")
                        .apexDisplay(30)
                        .foregroundStyle(ApexColor.textPrimary)
                    Text("kcal moved")
                        .font(.caption)
                        .foregroundStyle(ApexColor.textSecondary)
                }
            }
        }
    }

    private var recoveryTile: some View {
        tile(.recovery, title: "Recovery", systemImage: "waveform.path.ecg") {
            VStack(alignment: .leading, spacing: 2) {
                Text(sleptHours > 0 ? String(format: "%.1f", sleptHours) : "–")
                    .apexDisplay(36)
                    .foregroundStyle(sleptHours > 0 ? sleepColor : ApexColor.textSecondary)
                Text(sleptHours > 0 ? "hours of sleep" : "No sleep data")
                    .font(.caption)
                    .foregroundStyle(ApexColor.textSecondary)
                Text(healthKit.hrv > 0 ? "HRV \(Int(healthKit.hrv)) ms" : "HRV no data")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(healthKit.hrv > 0 ? hrvColor : ApexColor.textSecondary)
                    .padding(.top, 4)
            }
        }
    }

    private var nutritionTile: some View {
        tile(.nutrition, title: "Nutrition", systemImage: "fork.knife") {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(totalCaloriesToday)")
                    .apexDisplay(36)
                    .foregroundStyle(ApexColor.textPrimary)
                Text("kcal today")
                    .font(.caption)
                    .foregroundStyle(ApexColor.textSecondary)
                Text("\(todayMeals.count) meal\(todayMeals.count == 1 ? "" : "s") logged")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ApexColor.textSecondary)
                    .padding(.top, 4)
            }
        }
    }

    private var workoutsTile: some View {
        tile(.workouts, title: "Training", systemImage: "dumbbell.fill") {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(todayWorkouts.count)")
                    .apexDisplay(36)
                    .foregroundStyle(ApexColor.textPrimary)
                Text(todayWorkouts.isEmpty ? "No workout yet" : "workout\(todayWorkouts.count == 1 ? "" : "s") today")
                    .font(.caption)
                    .foregroundStyle(ApexColor.textSecondary)
                Label("\(profile?.workoutStreak ?? 0) day streak", systemImage: "flame.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle((profile?.workoutStreak ?? 0) > 0 ? ApexColor.danger : ApexColor.textSecondary)
                    .padding(.top, 4)
            }
        }
    }

    private var nextEvent: CalendarEvent? {
        calendar.todayEvents.first(where: { $0.endTime > Date() }) ?? calendar.todayEvents.first
    }

    private var calendarTile: some View {
        Button { detail = .calendar } label: {
            ApexTile(title: "Next event", systemImage: "calendar") {
                if let event = nextEvent {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(ApexColor.textPrimary)
                            .lineLimit(2)
                        Text(event.timeRange)
                            .font(.caption)
                            .foregroundStyle(ApexColor.textSecondary)
                    }
                }
            }
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: - Detail sheets

    private enum Detail: String, Identifiable {
        case activity, recovery, nutrition, workouts, calendar
        var id: String { rawValue }
        var title: String {
            switch self {
            case .activity:  return "Activity"
            case .recovery:  return "Recovery"
            case .nutrition: return "Nutrition"
            case .workouts:  return "Training"
            case .calendar:  return "Calendar"
            }
        }
    }

    private func detailSheet(_ item: Detail) -> some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    switch item {
                    case .activity:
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
                    case .recovery:
                        recoveryStatsSection
                    case .nutrition:
                        if todayMeals.isEmpty { emptyDetail("No meals logged today.") } else { nutritionSummarySection }
                    case .workouts:
                        if todayWorkouts.isEmpty { emptyDetail("No workouts logged today.") } else { todayWorkoutsSection }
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

    private var todayWorkoutsSection: some View {
        ApexSectionCard(title: "Today's Workouts", systemImage: "dumbbell.fill", accentColor: ApexColor.accent) {
            ForEach(todayWorkouts) { workout in
                HStack {
                    Image(systemName: workout.type.systemImage)
                        .foregroundStyle(Color.workoutTypeColor(workout.type))
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.type.rawValue)
                            .font(.subheadline.bold())
                            .foregroundStyle(ApexColor.textPrimary)
                        Text("\(workout.durationMinutes)m · \(workout.caloriesBurned) kcal")
                            .font(.caption)
                            .foregroundStyle(ApexColor.textSecondary)
                    }
                    Spacer()
                    XPBadge(amount: workout.xpEarned)
                }
            }
        }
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

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12:  return "Good morning,"
        case 12..<17: return "Good afternoon,"
        case 17..<22: return "Good evening,"
        default:      return "Hey,"
        }
    }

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
