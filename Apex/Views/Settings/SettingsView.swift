import SwiftUI
import SwiftData

/// Five groups, each on its own page, with what is set now shown next to it.
struct SettingsView: View {
    @Query private var profiles: [UserProfile]

    var claude: ClaudeService
    var github: GitHubService
    var healthKit: HealthKitService
    var calendar: CalendarService

    private var targetsSummary: String {
        let calories = profiles.first?.customCalorieTarget ?? 0
        return calories > 0 ? "\(calories.formatted()) kcal" : "Automatic"
    }

    private var coachSummary: String {
        if claude.demoMode { return "Demo mode" }
        return claude.isConfigured ? claude.provider.displayName : "Not set up"
    }

    var body: some View {
        List {
            Section {
                row("You", "person.fill", "Goals, sleep") { ProfileSettingsView() }
                row("Daily targets", "target", targetsSummary) { TargetSettingsView() }
                row("Coach", "brain.head.profile", coachSummary) { CoachSettingsView(claude: claude) }
                row("Connections", "link", github.isSignedIn ? "GitHub on" : "GitHub off") {
                    ConnectionSettingsView(github: github, healthKit: healthKit, calendar: calendar)
                }
                row("Your data", "externaldrive.fill", "Memory, backup") { DataSettingsView() }
            }
            .listRowBackground(ApexColor.cardBg)
        }
        .scrollContentBackground(.hidden)
        .background(ApexColor.background.ignoresSafeArea())
        .navigationTitle("Settings")
    }

    private func row<Page: View>(_ title: String, _ icon: String, _ value: String,
                                 @ViewBuilder page: @escaping () -> Page) -> some View {
        NavigationLink(destination: page) {
            LabeledContent {
                Text(value).foregroundStyle(ApexColor.textSecondary)
            } label: {
                Label(title, systemImage: icon).foregroundStyle(ApexColor.textPrimary)
            }
            .padding(.vertical, 6)
        }
    }

    static func parseTarget(_ text: String, range: ClosedRange<Int>) -> Int {
        let digits = text.filter(\.isNumber)
        guard let value = Int(digits), range.contains(value) else { return 0 }
        return value
    }

    /// The server's models, plus the saved one if the server doesn't have it, so the picker can show what is set.
    static func localModelChoices(installed: [String], current: String) -> [String] {
        guard current.isNotEmpty, !AIProvider.localModelInstalled(current, in: installed) else { return installed }
        return [current] + installed
    }
}

// MARK: - You

private struct ProfileSettingsView: View {
    @Environment(\.modelContext) private var context
    @Query private var profiles: [UserProfile]
    @State private var name = ""
    @State private var showingSetup = false

    var body: some View {
        List {
            Section {
                LabeledContent("Name") {
                    TextField("Your name", text: $name)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                }
                Button("Sleep times and goals") { showingSetup = true }
            } footer: {
                Text("Today's plan is built around your goals and stays between your sleep times.")
                    .foregroundStyle(ApexColor.textSecondary)
            }
            .listRowBackground(ApexColor.cardBg)
        }
        .settingsPage("You")
        .sheet(isPresented: $showingSetup) { SleepGoalsSetupView() }
        .onAppear { name = profiles.first?.name ?? "" }
        .onDisappear(perform: save)
    }

    private func save() {
        if let profile = profiles.first {
            profile.name = name
        } else if name.isNotEmpty {
            context.insert(UserProfile(name: name))
        }
    }
}

// MARK: - Daily targets

private struct TargetSettingsView: View {
    @Query private var profiles: [UserProfile]
    @State private var calories = ""
    @State private var protein = ""
    private var profile: UserProfile? { profiles.first }

    var body: some View {
        List {
            Section {
                row("Calories", unit: "kcal", text: $calories)
                row("Protein", unit: "g", text: $protein)
            } footer: {
                Text("Leave empty to use an estimate from your latest weigh-in or Health weight (33 kcal and 1.8 g protein per kg, 500 kcal less with a Lose fat goal). Nutrition and the coach use these numbers.")
                    .foregroundStyle(ApexColor.textSecondary)
            }
            .listRowBackground(ApexColor.cardBg)
        }
        .settingsPage("Daily targets")
        .onAppear {
            calories = (profile?.customCalorieTarget ?? 0) > 0 ? "\(profile?.customCalorieTarget ?? 0)" : ""
            protein = (profile?.customProteinTarget ?? 0) > 0 ? "\(profile?.customProteinTarget ?? 0)" : ""
        }
    }

    private func row(_ label: String, unit: String, text: Binding<String>) -> some View {
        LabeledContent(label) {
            HStack {
                TextField("Auto", text: text)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(ApexColor.textPrimary)
                    .keyboardType(.numberPad)
                    .frame(maxWidth: 100)
                    .onChange(of: text.wrappedValue) { _, _ in save() }
                Text(unit)
            }
        }
    }

    /// Anything that isn't a sensible whole number clears the target, so the weight estimate takes over again.
    private func save() {
        guard let profile else { return }
        profile.customCalorieTarget = SettingsView.parseTarget(calories, range: 800...8000)
        profile.customProteinTarget = SettingsView.parseTarget(protein, range: 20...400)
    }
}

// MARK: - Connections

private struct ConnectionSettingsView: View {
    var github: GitHubService
    var healthKit: HealthKitService
    var calendar: CalendarService

    var body: some View {
        List {
            Section {
                if github.isSignedIn {
                    LabeledContent(github.login ?? "Signed in") {
                        Button("Sign out", role: .destructive) { github.signOut() }
                            .buttonStyle(.borderless)
                    }
                } else {
                    Button("Sign in with GitHub") { Task { await github.signIn() } }
                        .disabled(github.config == nil)
                }
            } header: {
                Text("GitHub").foregroundStyle(ApexColor.textSecondary)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(github.config == nil
                         ? "GitHub sign-in isn't set up in this build."
                         : "Today's commits go into your AI coach context. Apex can only read.")
                        .foregroundStyle(ApexColor.textSecondary)
                    if github.isLoading {
                        Text("Checking GitHub...").foregroundStyle(ApexColor.textSecondary)
                    } else if let error = github.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(ApexColor.warning)
                    } else if github.isSignedIn, github.lastFetched != nil {
                        Label("\(github.todayCommits) commit\(github.todayCommits == 1 ? "" : "s") today", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(ApexColor.success)
                    }
                }
            }
            .listRowBackground(ApexColor.cardBg)

            Section {
                LabeledContent("Health", value: healthKit.healthNotice == nil ? "Connected" : "No data")
                LabeledContent("Calendar", value: calendar.isAuthorized ? "Connected" : "Off")
            } header: {
                Text("On this iPhone").foregroundStyle(ApexColor.textSecondary)
            } footer: {
                Text(healthKit.healthNotice ?? "Change what Apex may read in the iPhone's own Settings app.")
                    .foregroundStyle(ApexColor.textSecondary)
            }
            .listRowBackground(ApexColor.cardBg)
        }
        .settingsPage("Connections")
    }
}

// MARK: - Your data

private struct DataSettingsView: View {
    @State private var showingMemory = false

    var body: some View {
        List {
            Section {
                Button("What the coach remembers") { showingMemory = true }
                    .listRowBackground(ApexColor.cardBg)
            }
            BackupSection()
        }
        .settingsPage("Your data")
        .sheet(isPresented: $showingMemory) { CoachMemoryView() }
    }
}

private extension View {
    func settingsPage(_ title: String) -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(ApexColor.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}
