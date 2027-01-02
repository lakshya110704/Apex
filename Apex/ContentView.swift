import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SleepSetup.key) private var sleepData = Data()
    @Query private var profiles: [UserProfile]
    @Query(sort: \MorningCheckIn.date, order: .reverse) private var checkIns: [MorningCheckIn]

    @Query(sort: \EveningCheckIn.date, order: .reverse) private var eveningCheckIns: [EveningCheckIn]

    @State private var healthKit    = HealthKitService()
    @State private var claude       = ClaudeService()
    @State private var gamification = GamificationService()
    @State private var calendar     = CalendarService()
    @State private var github       = GitHubService()
    @State private var focusTimer   = FocusTimerService()
    @State private var weightPicker = WeightPicker()
    @State private var selectedTab  = 0
    @State private var showMorningCheckIn  = false
    @State private var showEveningCheckIn  = false
    @State private var showSetup           = false
    /// Set once launch has shown its check-in, so becoming active at launch doesn't do it twice.
    @State private var launched = false

    private var todayCheckInDone: Bool {
        checkIns.first.map { $0.date.isToday && $0.isComplete } ?? false
    }
    private var todayEveningDone: Bool {
        eveningCheckIns.first.map { $0.date.isToday } ?? false
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            TodayView(healthKit: healthKit, claude: claude, gamification: gamification, calendar: calendar, github: github, focusTimer: focusTimer, weightPicker: weightPicker, selectedTab: $selectedTab)
                .tabItem { Label("Today",    systemImage: "sun.max.fill") }
                .tag(0)

            WorkoutsView(gamification: gamification, healthKit: healthKit, claude: claude, weightPicker: weightPicker)
                .tabItem { Label("Workouts", systemImage: "dumbbell.fill") }
                .tag(1)

            NutritionView(claude: claude, gamification: gamification, healthKit: healthKit)
                .tabItem { Label("Nutrition", systemImage: "fork.knife") }
                .tag(2)

            ApexProgressView(claude: claude, healthKit: healthKit)
                .tabItem { Label("Progress", systemImage: "chart.bar.fill") }
                .tag(3)

            CoachView(claude: claude, healthKit: healthKit, calendar: calendar, github: github, gamification: gamification)
                .tabItem { Label("Coach", systemImage: "brain.head.profile") }
                .tag(4)
        }
        .tint(ApexColor.accent)
        .sensoryFeedback(.selection, trigger: selectedTab)
        .fullScreenCover(isPresented: $showMorningCheckIn, onDismiss: {
            pickWeights()
            // Only the evening one can follow; the morning one was just finished.
            if DailyLoop.dueCheckIn(morningDone: true, eveningDone: todayEveningDone) == .evening { showEveningCheckIn = true }
        }) {
            MorningCheckInView(healthKit: healthKit, claude: claude)
        }
        .fullScreenCover(isPresented: $showSetup, onDismiss: showDueCheckIn) {
            SleepGoalsSetupView()
        }
        .fullScreenCover(isPresented: $showEveningCheckIn) {
            EveningCheckInView(claude: claude, healthKit: healthKit)
        }
        .onAppear {
            // Create default profile if needed
            if profiles.isEmpty {
                let profile = UserProfile(name: "")
                context.insert(profile)
                gamification.fetchOrCreateAchievements(context: context)
            }
            if let plan = TrainingPlan.bundled,
               let profile = (try? context.fetch(FetchDescriptor<UserProfile>()))?.first {
                TrainingSetup.applyIfNeeded(plan, profile: profile, context: context)
            }

            focusTimer.restore()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                launched = true
                showDueCheckIn()
            }

            // Heavy condensed large titles
            UINavigationBar.appearance().largeTitleTextAttributes = [
                .font: UIFont.systemFont(ofSize: 34, weight: .heavy, width: .condensed)
            ]

            // Tab bar follows the system appearance
            let appearance = UITabBarAppearance()
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = ApexColor.tabBar
            UITabBar.appearance().standardAppearance = appearance
            UITabBar.appearance().scrollEdgeAppearance = appearance
        }
        // Permission prompts wait until setup is done or skipped, so they don't cover it.
        .task(id: SleepSetup.decode(sleepData).needsSetup) {
            guard !SleepSetup.decode(sleepData).needsSetup else { return }
            await gamification.notifications.requestAuthorization()
            gamification.notifications.scheduleWeeklyReview()
        }
        .onChange(of: healthKit.lastRefresh) {
            matchWatchWorkouts()
            pickWeights()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                resume()
            case .background:
                if let profile = profiles.first {
                    gamification.notifications.scheduleReminderIfNeeded(profile: profile, restDay: isRestDay)
                }
            default:
                break
            }
        }
    }

    /// Apex can stay in memory for days, so coming back has to do what a launch does.
    private func resume() {
        focusTimer.refresh()
        guard launched else { return }
        showDueCheckIn()
        guard DailyLoop.needsRefresh(last: healthKit.lastRefresh) else { return }
        Task {
            await healthKit.fetchAllTodayData()
            await calendar.fetchTodayEvents()
            await github.refresh()
        }
    }

    /// Joins Watch workouts to the sessions logged here, and lets a streak lapse after a missed day.
    private func matchWatchWorkouts() {
        Task {
            var watch: [WatchMatching.Watch] = []
            for workout in healthKit.recentWorkouts {
                watch.append(.init(uuid: workout.uuid.uuidString,
                                   type: HealthKitService.workoutType(from: workout.workoutActivityType),
                                   start: workout.startDate, minutes: Int(workout.duration / 60),
                                   heartRate: await healthKit.fetchAverageHeartRate(during: workout),
                                   calories: Int(workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()) ?? 0)))
            }
            guard let profile = profiles.first else { return }
            let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
            for match in WatchMatching.matches(watch: watch, sessions: sessions) {
                gamification.settleXP(-WatchMatching.apply(match, in: context), profile: profile)
            }
            gamification.updateWorkoutStreak(profile: profile, context: context)
            try? context.save()
        }
    }

    /// On a gym day, gets the weights as soon as last night's sleep and the check-in are in.
    private func pickWeights() {
        let checkInDue = DailyLoop.dueCheckIn(morningDone: todayCheckInDone, eveningDone: true) == .morning
        guard healthKit.lastRefresh != nil, !showMorningCheckIn, !checkInDue, WorkoutDraftStore.load() == nil,
              let session = TrainingPlan.bundled?.session(on: Date(), changes: .load()) else { return }
        let done = (try? context.fetch(FetchDescriptor<WorkoutSession>()))?.contains { $0.planKey == session.key } ?? false
        guard !done else { return }
        Task { await weightPicker.prepare(session, claude: claude, healthKit: healthKit, context: context) }
    }

    /// Nothing planned today, so the streak is not at risk.
    private var isRestDay: Bool {
        let entries = (try? context.fetch(FetchDescriptor<WorkoutScheduleEntry>())) ?? []
        guard entries.contains(where: \.isEnabled) else { return false }
        return PlanChanges.planned(on: Date(), entries: entries, changes: .load(), plan: TrainingPlan.bundled).isEmpty
    }

    private func showDueCheckIn() {
        guard !showMorningCheckIn, !showEveningCheckIn, !showSetup else { return }
        // Goals and sleep times come before the first plan.
        if SleepSetup.load().needsSetup {
            showSetup = true
            return
        }
        switch DailyLoop.dueCheckIn(morningDone: todayCheckInDone, eveningDone: todayEveningDone) {
        case .morning: showMorningCheckIn = true
        case .evening: showEveningCheckIn = true
        case nil:      break
        }
    }
}
