import SwiftUI
import SwiftData

struct CoachView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workouts: [WorkoutSession]
    @Query(sort: \MealEntry.date, order: .reverse) private var meals: [MealEntry]
    @Query(filter: #Predicate<DailyPlan> { _ in true }, sort: \DailyPlan.date, order: .reverse)
    private var plans: [DailyPlan]
    @Query private var profiles: [UserProfile]
    @Query(sort: \MorningCheckIn.date, order: .reverse) private var checkIns: [MorningCheckIn]
    @Query private var scheduleEntries: [WorkoutScheduleEntry]
    @Query(sort: \CoachMessageRecord.timestamp) private var chatHistory: [CoachMessageRecord]
    @Query(sort: \CoachMemory.createdAt, order: .reverse) private var memories: [CoachMemory]
    @Query(sort: \WeeklyReview.weekStart, order: .reverse) private var reviews: [WeeklyReview]

    private var profile: UserProfile? { profiles.first }
    private var todayCheckIn: MorningCheckIn? { checkIns.first(where: { $0.date.isToday }) }

    var claude: ClaudeService
    var healthKit: HealthKitService
    var calendar: CalendarService
    var github: GitHubService
    var gamification: GamificationService

    @State private var messages: [ChatMessage] = []
    @State private var inputText = ""
    @State private var isTyping = false
    @State private var scrollProxy: ScrollViewProxy?
    @FocusState private var inputFocused: Bool
    @State private var showingMemory = false
    /// Error bubbles are shown but never saved or sent back to the model.
    @State private var offlineIDs: Set<UUID> = []
    @State private var loadedHistory = false
    /// What the coach saved from a given reply (memories and schedule changes), shown as a chip under it.
    @State private var savedFromReply: [UUID: [String]] = [:]
    /// Food the coach logged from a given reply, shown with an Undo button.
    @State private var mealsFromReply: [UUID: [MealEntry]] = [:]

    private var todayPlan: DailyPlan? { plans.first(where: { $0.date.isToday }) }

    // MARK: - Coach Stance

    private enum CoachStance {
        case noData, fullSend, measured, recovery, rest

        var label: String {
            switch self {
            case .noData:    return "No Data"
            case .fullSend:  return "Full Send"
            case .measured:  return "Measured"
            case .recovery:  return "Recovery"
            case .rest:      return "Rest Day"
            }
        }
        var icon: String {
            switch self {
            case .noData:    return "questionmark.circle.fill"
            case .fullSend:  return "flame.fill"
            case .measured:  return "bolt.fill"
            case .recovery:  return "leaf.fill"
            case .rest:      return "moon.fill"
            }
        }
        var color: Color {
            switch self {
            case .noData:    return ApexColor.textSecondary
            case .fullSend:  return ApexColor.accent
            case .measured:  return ApexColor.accentCyan
            case .recovery:  return ApexColor.warning
            case .rest:      return ApexColor.textSecondary
            }
        }
        var description: String {
            switch self {
            case .noData:    return "Needs sleep or HRV data. Allow Health access and sync your Watch."
            case .fullSend:  return "HRV & sleep are strong. No excuses today."
            case .measured:  return "Train smart. Not your best day, not your worst."
            case .recovery:  return "Light work only. Body needs to rebuild."
            case .rest:      return "Metrics say rest. Honor it."
            }
        }
    }

    private var coachStance: CoachStance {
        let hrv = healthKit.hrv
        let avgHRV = healthKit.weeklyAvgHRV
        let slept = SleepSetup.load().sleptHours(health: healthKit.sleepHoursLast)
        // 0 means no sleep recorded, which counts neither for nor against.
        let sleepScore = slept > 0 ? todayCheckIn?.sleepScore ?? Int(slept / 8.0 * 100) : 0
        let energy = todayCheckIn?.energyLevel ?? 3

        // No sleep or HRV reading at all: don't present a default as a measurement.
        if hrv == 0 && sleepScore == 0 { return .noData }

        let hrvGood = avgHRV > 0 ? hrv >= avgHRV * 0.9 : true
        let sleepGood = sleepScore == 0 || sleepScore >= 65
        let energyGood = energy >= 3

        let goodCount = [hrvGood, sleepGood, energyGood].filter { $0 }.count

        switch goodCount {
        case 3:       return .fullSend
        case 2:       return .measured
        case 1:       return .recovery
        default:      return .rest
        }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ZStack {
                ApexColor.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Chat messages
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 12) {
                                readinessCard
                                if messages.isEmpty {
                                    welcomePrompts
                                }
                                if !memories.isEmpty || hasEarlierChats {
                                    memoryStrip
                                }
                                ForEach(messages) { message in
                                    messageBubble(message)
                                        .id(message.id)
                                    if let saved = savedFromReply[message.id], !saved.isEmpty {
                                        savedChip(saved)
                                    }
                                    ForEach(mealsFromReply[message.id] ?? []) { meal in
                                        mealChip(meal, from: message.id)
                                    }
                                }
                                if isTyping {
                                    typingIndicator
                                        .id("typing")
                                }
                            }
                            .padding()
                        }
                        .scrollDismissesKeyboard(.immediately)
                        .onAppear { scrollProxy = proxy }
                        .onChange(of: messages.count) { _, _ in
                            withAnimation { scrollProxy?.scrollTo(messages.last?.id, anchor: .bottom) }
                        }
                        .onChange(of: isTyping) { _, typing in
                            if typing { withAnimation { scrollProxy?.scrollTo("typing", anchor: .bottom) } }
                        }
                    }

                    if messages.isEmpty { promptChips }

                    Text(claude.demoMode
                         ? "Demo mode: built-in sample replies, nothing is sent. Add a key in Settings for real coaching."
                         : "AI coaching based on your logged data. Not medical advice.")
                        .font(.caption2)
                        .foregroundStyle(ApexColor.textSecondary)
                        .padding(.bottom, 4)

                    // Input bar
                    inputBar
                }
            }
            .navigationTitle("Apex Coach")
            .onAppear(perform: loadTodaysChat)
            .sheet(isPresented: $showingMemory) {
                CoachMemoryView(onForgetChats: {
                    messages.removeAll()
                    savedFromReply.removeAll()
                    mealsFromReply.removeAll()
                    offlineIDs.removeAll()
                })
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingMemory = true } label: {
                        Image(systemName: "brain")
                    }
                    .accessibilityLabel("Coach memory")
                    .foregroundStyle(ApexColor.accent)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { inputFocused = false }
                        .foregroundStyle(ApexColor.accent)
                }
            }
        }
    }

    // MARK: - Stance Banner

    private var readinessCard: some View {
        let stance = coachStance
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: stance.icon).foregroundStyle(stance.color)
                Text("Today's call").apexLabel()
            }
            Text(stance.label)
                .apexDisplay(40)
                .foregroundStyle(stance.color)
            Text(stance.description)
                .font(.subheadline)
                .foregroundStyle(ApexColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if todayCalorieInfo != nil || todayProteinInfo != nil {
                HStack(spacing: 10) {
                    if let cal = todayCalorieInfo { statChip(value: cal, label: "kcal left", color: ApexColor.danger) }
                    if let pro = todayProteinInfo { statChip(value: pro, label: "g protein", color: ApexColor.accent) }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ApexColor.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(stance.color.opacity(0.35), lineWidth: 1)
        )
    }

    private var todayCalorieInfo: String? {
        let profile = profiles.first
        let target = calorieTarget(for: profile)
        guard target > 0 else { return nil }
        let eaten = todayMeals.reduce(0) { $0 + $1.estimatedCalories }
        return "\(target - eaten)"
    }

    private var todayProteinInfo: String? {
        guard let profile, profile.name.isNotEmpty else { return nil }
        let target = proteinTarget(for: profile)
        guard target > 0 else { return nil }
        let eaten = Int(todayMeals.reduce(0.0) { $0 + $1.proteinGrams })
        return "\(target - eaten)"
    }

    private var todayMeals: [MealEntry] { meals.filter { $0.date.isToday } }

    private var bodyWeight: Double {
        WeighInStore.weight(health: healthKit.weight, typed: WeighInStore.load())
    }

    private func calorieTarget(for profile: UserProfile?) -> Int {
        guard let profile else { return 0 }
        return NutritionTargets.calories(weightKg: bodyWeight, custom: profile.customCalorieTarget,
                                         losingFat: NutritionTargets.wantsFatLoss(memories.map(\.item)))
    }

    private func proteinTarget(for profile: UserProfile?) -> Int {
        NutritionTargets.protein(weightKg: bodyWeight, custom: profile?.customProteinTarget ?? 0)
    }

    private func statChip(value: String, label: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(value)
                .font(.headline.bold())
                .foregroundStyle(color)
            Text(label)
                .font(.caption)
                .foregroundStyle(ApexColor.textSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }

    // MARK: - Memory

    private var hasEarlierChats: Bool {
        guard let first = chatHistory.first else { return false }
        return !first.timestamp.isToday
    }

    private var memorySummary: String {
        let goals = memories.filter { $0.kind == .goal }.count
        let notes = memories.count - goals
        var parts: [String] = []
        if goals > 0 { parts.append("\(goals) goal\(goals == 1 ? "" : "s")") }
        if notes > 0 { parts.append("\(notes) note\(notes == 1 ? "" : "s")") }
        if hasEarlierChats { parts.append("earlier chats") }
        return "Remembers " + ListFormatter.localizedString(byJoining: parts)
    }

    private var memoryStrip: some View {
        Button { showingMemory = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "brain").foregroundStyle(ApexColor.accent)
                Text(memorySummary)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ApexColor.textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ApexColor.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(ApexColor.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    private func savedChip(_ labels: [String]) -> some View {
        Button { showingMemory = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                Text("Saved \(labels.joined(separator: ", ")). Today's plan will update.")
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(ApexColor.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(ApexColor.accent.opacity(0.12))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.leading, 36)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func mealChip(_ meal: MealEntry, from reply: UUID) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
            Text("Logged \(meal.mealType.rawValue.lowercased()): \(meal.estimatedCalories) kcal, \(Int(meal.proteinGrams)) g protein")
                .multilineTextAlignment(.leading)
            Button("Undo") { undo(meal, from: reply) }
                .underline()
                .frame(minHeight: 32)
                .accessibilityLabel("Undo logging \(meal.mealDescription)")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(ApexColor.accent)
        .padding(.horizontal, 12)
        .background(ApexColor.accent.opacity(0.12))
        .clipShape(Capsule())
        .padding(.leading, 36)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Saves food the coach heard in chat, the same way Nutrition does. The same food twice in a day is skipped.
    private func log(_ items: [CoachMemoryEngine.LoggedMeal]) -> [MealEntry] {
        var known = todayMeals.map(\.mealDescription)
        var added: [MealEntry] = []
        for item in items where !CoachMemoryEngine.isDuplicate(item.text, of: known) {
            let entry = MealEntry(date: item.date, mealType: item.type, mealDescription: item.text,
                                  estimatedCalories: item.calories, proteinGrams: item.protein,
                                  carbsGrams: item.carbs, fatGrams: item.fat)
            context.insert(entry)
            if let profile { gamification.processMeal(entry, profile: profile, context: context) }
            known.append(item.text)
            added.append(entry)
        }
        if !added.isEmpty { try? context.save() }
        return added
    }

    private func undo(_ meal: MealEntry, from reply: UUID) {
        mealsFromReply[reply]?.removeAll { $0.id == meal.id }
        if let profile { gamification.settleXP(-meal.xpEarned, profile: profile) }
        context.delete(meal)
        try? context.save()
    }

    /// Picks up today's conversation where it was left. Earlier days stay in memory, not on screen.
    private func loadTodaysChat() {
        guard !loadedHistory else { return }
        loadedHistory = true
        guard messages.isEmpty else { return }
        messages = chatHistory.filter { $0.timestamp.isToday }.map(\.chatMessage)
    }

    private func save(_ message: ChatMessage) {
        context.insert(CoachMessageRecord(message))
        try? context.save()
    }

    /// Stores what the coach asked to remember, skipping anything already saved. Returns what was new.
    private func remember(_ items: [CoachMemoryEngine.Item]) -> [CoachMemoryEngine.Item] {
        var known = memories.map(\.text)
        var added: [CoachMemoryEngine.Item] = []
        for item in items where !CoachMemoryEngine.isDuplicate(item.text, of: known) {
            context.insert(CoachMemory(kind: item.kind, text: item.text, addedByCoach: true,
                                       validFrom: item.validFrom, validUntil: item.validUntil))
            known.append(item.text)
            added.append(item)
        }
        if !added.isEmpty { try? context.save() }
        return added
    }

    /// Applies weekly schedule changes the coach heard in chat. A session of the same type on the same day is updated,
    /// otherwise a new one is added. Everything changed is marked so it shows in Coach Memory and can be undone there.
    private func applySchedule(_ changes: [PlanUpdateEngine.ScheduleChange]) -> [String] {
        guard !changes.isEmpty else { return [] }
        for change in changes {
            WorkoutScheduleEntry.apply(change, to: scheduleEntries, in: context)
        }
        try? context.save()
        return changes.map { "schedule: " + PlanUpdateEngine.describe($0) }
    }

    // MARK: - Welcome Prompts

    private var welcomePrompts: some View {
        VStack(spacing: 6) {
            Text("Ask anything about your day")
                .font(.headline)
                .foregroundStyle(ApexColor.textPrimary)
            Text("Answers are based on the data you have logged. Tap a question below or type your own.")
                .font(.subheadline)
                .foregroundStyle(ApexColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 16)
    }

    private var promptChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(quickPrompts, id: \.self) { prompt in
                    Button { sendMessage(prompt) } label: {
                        Text(prompt)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(ApexColor.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(ApexColor.cardBg)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(isTyping || !canSend)
                }
            }
        }
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .frame(height: 46)
        .padding(.bottom, 4)
    }

    private var quickPrompts: [String] {
        [
            "Can I have ice cream tonight?",
            "Should I skip today's workout?",
            "Am I overtraining this week?",
            "What should I eat right now?",
            "Is my recovery good enough to push hard today?",
        ]
    }

    // MARK: - Message Bubble

    private func messageBubble(_ message: ChatMessage) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            if message.role == .assistant {
                Image(systemName: "brain.head.profile")
                    .font(.caption)
                    .foregroundStyle(ApexColor.accent)
                    .frame(width: 28, height: 28)
                    .background(ApexColor.accent.opacity(0.15))
                    .clipShape(Circle())
            }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
                Text(message.role == .assistant ? CoachMarkdown.attributed(message.content) : AttributedString(message.content))
                    .font(.subheadline)
                    .foregroundStyle(ApexColor.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(message.role == .user ? ApexColor.accent : ApexColor.cardBg)
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                Text(message.timestamp.shortTime)
                    .font(.caption2)
                    .foregroundStyle(ApexColor.textSecondary)
            }
            .frame(maxWidth: UIScreen.main.bounds.width * 0.75, alignment: message.role == .user ? .trailing : .leading)

            if message.role == .user {
                Image(systemName: "person.circle.fill")
                    .font(.caption)
                    .foregroundStyle(ApexColor.textSecondary)
                    .frame(width: 28, height: 28)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }

    // MARK: - Typing Indicator

    private var typingIndicator: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Image(systemName: "brain.head.profile")
                .font(.caption)
                .foregroundStyle(ApexColor.accent)
                .frame(width: 28, height: 28)
                .background(ApexColor.accent.opacity(0.15))
                .clipShape(Circle())

            HStack(spacing: 4) {
                ForEach(0..<3) { i in
                    Circle()
                        .fill(ApexColor.textSecondary)
                        .frame(width: 6, height: 6)
                        .animation(
                            .easeInOut(duration: 0.6).repeatForever().delay(Double(i) * 0.2),
                            value: isTyping
                        )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(ApexColor.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 16))

            Spacer()
        }
    }

    // MARK: - Input Bar

    private var canSend: Bool {
        claude.isConfigured
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField("Ask your coach...", text: $inputText, axis: .vertical)
                .font(.subheadline)
                .foregroundStyle(ApexColor.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(ApexColor.cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .lineLimit(1...4)
                .focused($inputFocused)
                .submitLabel(.send)
                .onSubmit {
                    let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard text.isNotEmpty, canSend else { return }
                    sendMessage(text)
                }

            Button {
                let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard text.isNotEmpty else { return }
                sendMessage(text)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(inputText.trimmingCharacters(in: .whitespaces).isEmpty || !canSend
                                     ? ApexColor.textSecondary
                                     : ApexColor.accent)
            }
            .disabled(inputText.trimmingCharacters(in: .whitespaces).isEmpty || isTyping || !canSend)
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(ApexColor.cardBg2)
        .overlay(
            VStack { Divider().background(ApexColor.cardBg2) ; Spacer() },
            alignment: .top
        )
    }

    // MARK: - Send

    private func sendMessage(_ text: String) {
        inputText = ""
        let userMsg = ChatMessage(role: .user, content: text)
        messages.append(userMsg)
        save(userMsg)
        isTyping = true

        // Earlier days go in as a recap; only today's (saved) turns are sent as chat turns.
        let earlier = chatHistory.map(\.chatMessage).filter { !$0.timestamp.isToday }
        var memoryBlock = CoachMemoryEngine.promptSection(memories: memories.map(\.item), history: earlier)
        if let review = reviews.first {
            let section = WeeklyReviewEngine.coachSection(weekStart: review.weekStart, text: review.text, accepted: review.accepted)
            if section.isNotEmpty { memoryBlock += (memoryBlock.isEmpty ? "" : "\n\n") + section }
        }
        let turns = CoachMemoryEngine.currentSession(messages.filter { !offlineIDs.contains($0.id) })

        Task {
            do {
                let apexCtx = buildApexContext()
                let raw = try await claude.chat(messages: turns, context: apexCtx, memory: memoryBlock)
                let (withoutMemory, saves) = CoachMemoryEngine.extract(from: raw)
                let (withoutSchedule, scheduleChanges) = PlanUpdateEngine.extractScheduleChanges(from: withoutMemory)
                let (response, eaten) = CoachMemoryEngine.extractMeals(from: withoutSchedule)
                let assistantMsg = ChatMessage(role: .assistant,
                                               content: response.isEmpty ? (eaten.isEmpty ? raw : "Logged.") : response)
                messages.append(assistantMsg)
                save(assistantMsg)
                let saved = remember(saves).map(\.savedLabel) + applySchedule(scheduleChanges)
                if !saved.isEmpty { savedFromReply[assistantMsg.id] = saved }
                mealsFromReply[assistantMsg.id] = log(eaten)
            } catch {
                let errMsg = ChatMessage(role: .assistant, content: "Coach offline: \(error.localizedDescription)")
                offlineIDs.insert(errMsg.id)
                messages.append(errMsg)
            }
            isTyping = false
        }
    }

    // MARK: - Context Builder

    private func buildApexContext() -> ApexContext {
        let cal = Calendar.current
        let mealsToday = meals.filter { $0.date.isToday }
        let workoutsToday = workouts.filter { cal.isDateInToday($0.date) }
        let profile = profiles.first

        // Nutrition
        let totalCalories = mealsToday.reduce(0) { $0 + $1.estimatedCalories }
        let totalProtein  = mealsToday.reduce(0.0) { $0 + $1.proteinGrams }
        let totalCarbs    = mealsToday.reduce(0.0) { $0 + $1.carbsGrams }
        let totalFat      = mealsToday.reduce(0.0) { $0 + $1.fatGrams }
        let cTarget = calorieTarget(for: profile)
        let pTarget = proteinTarget(for: profile)

        // Schedule vs actual, with moves, skips and a tournament applied
        let now = Date()
        let changes = PlanChanges.load()
        let plannedToday = PlanChanges.planned(on: now, entries: scheduleEntries, changes: changes, plan: TrainingPlan.bundled)
            .map(\.rawValue)
        let completedToday = workoutsToday.map { $0.type.rawValue }

        // Workouts logged in Apex this week
        let weekStart = WeeklyReviewEngine.date(ofWeekday: 2)  // Monday, like the missed count below
        let weeklyApexWorkouts = workouts.filter { $0.date >= weekStart }.count

        // Missed workouts this week
        var missedCount = 0
        for entry in scheduleEntries where entry.isEnabled {
            let dayDate = WeeklyReviewEngine.date(ofWeekday: entry.dayOfWeek)
            if entry.isActive(on: dayDate), dayDate < Date() && !cal.isDateInToday(dayDate) {
                let done = workouts.contains { cal.isDate($0.date, inSameDayAs: dayDate) && $0.type == entry.workoutType }
                if !done { missedCount += 1 }
            }
        }

        let sleptHours = SleepSetup.load().sleptHours(health: healthKit.sleepHoursLast)
        let todayInfo = CoachMemoryEngine.todayBlock(
            now: now,
            today: trainingLines(on: now, changes: changes),
            tomorrow: trainingLines(on: cal.date(byAdding: .day, value: 1, to: now) ?? now, changes: changes),
            plan: todayPlan.map { plan in
                PlanParser.blocks(from: plan.planText).map {
                    "\($0.time) \($0.activity)" + (plan.doneKeys.contains($0.key) ? " (done)" : "")
                }
            } ?? [],
            meals: mealsToday.map {
                "\($0.date.shortTime) \($0.mealType.rawValue): \($0.mealDescription) (\($0.estimatedCalories) kcal, \(Int($0.proteinGrams))g protein)"
            })

        return ApexContext(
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
            sleepSchedule: SleepSetup.load().schedule,
            focusProjects: todayCheckIn?.focusProjectNames ?? [],
            customNote: todayCheckIn?.customFocusNote ?? "",
            recentWorkoutTypes: Array(workouts.prefix(7).map { $0.type.rawValue }),
            liftLines: LiftProgress.coachLines(workouts),
            todayMealCalories: totalCalories,
            todayMeals: mealsToday.count,
            calorieTarget: cTarget,
            proteinTarget: pTarget,
            proteinGrams: totalProtein,
            carbsGrams: totalCarbs,
            fatGrams: totalFat,
            scheduledWorkoutsToday: plannedToday,
            completedWorkoutsToday: completedToday,
            weeklyMissedWorkouts: missedCount,
            currentStreak: profile?.workoutStreak ?? 0,
            xpToday: workoutsToday.reduce(0) { $0 + $1.xpEarned },
            weeklyApexWorkouts: weeklyApexWorkouts,
            calendarEvents: calendar.todayEvents.map { $0.summary },
            githubCommitsToday: github.todayCommits,
            githubActiveRepos: github.activeRepos,
            planInfo: todayInfo
        )
    }

    /// The sessions on `date` with their times, and the training plan's line for it.
    private func trainingLines(on date: Date, changes: PlanChanges) -> [String] {
        let weekday = Calendar.current.component(.weekday, from: date)
        let items = scheduleEntries.filter { $0.dayOfWeek == weekday && $0.isActive(on: date) }.map(\.planItem)
        var lines = PlanChanges.planned(on: date, entries: scheduleEntries, changes: changes, plan: TrainingPlan.bundled)
            .map { type in
                PlanUpdateEngine.sessionLabel(items.first { $0.type == type } ?? .init(type: type, startMinutes: nil))
            }
        if let plan = TrainingPlan.bundled {
            let line = plan.dayLine(on: date, changes: changes, gymAt: items.first { $0.type == .gym }?.startMinutes)
            lines.append(line.replacingOccurrences(of: "Training plan today: ", with: "Training plan: "))
        }
        return lines
    }
}
