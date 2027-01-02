# Apex - Build Log

A running journal of everything built, why it was built, and how it works.

---

## Session 1 - Foundation

### What
Built the entire Apex app from scratch.

### Why
Wanted a personal life-tracking app with gamification - something that actually uses all the health data on the Apple Watch and gives intelligent feedback, not just charts.

### Stack decisions
- **SwiftUI + SwiftData** - native iOS, no backend, fast, offline-first
- **HealthKit** - reads Apple Watch data (sleep, HRV, activity rings, workouts)
- **Gemini 2.5 Flash** (via Google AI API, stored under the key name `apex_claude_api_key` in UserDefaults) - free tier, used for meal analysis, daily plan generation, and coach chat
- **XcodeGen** (`project.yml`) - generates the `.xcodeproj` so the project config lives in version control rather than a binary

### Core architecture
```
Models/         - SwiftData @Model classes
Services/       - @Observable services (HealthKit, AI, Gamification)
Views/          - Feature views organised by tab
```

**5 tabs:** Today | Workouts | Nutrition | Progress | Coach

### Models built
| Model | Purpose |
|---|---|
| `UserProfile` | Name, XP, streaks, API key, GitHub username |
| `WorkoutSession` | Tennis + gym sessions, HealthKit UUID for dedup |
| `GymExercise` | Individual exercises linked to a session (cascade delete) |
| `TennisDetails` | Encoded as JSON string on WorkoutSession to avoid optional relationship complexity |
| `MealEntry` | Photo or text meal log with macro breakdown |
| `DailyPlan` | AI-generated day plan, stores raw JSON + user modifications |
| `Achievement` | 15 achievements seeded on first launch |
| `Project` | Focus projects (startup, study, fitness, etc.) |
| `MorningCheckIn` | Daily energy/sleep check-in, links to focus projects |

### Gamification
- XP points system with 10 levels
- Daily streaks (workout + meal)
- 15 achievements (seeded by `GamificationService.fetchOrCreateAchievements()`)
- `XPBadge` component shown everywhere XP is awarded

### Services
- **HealthKitService** - reads activity rings, sleep, HRV, resting HR, recent workouts, step count
- **ClaudeService** - Gemini API wrapper; meal photo analysis, daily plan JSON, chat
- **GamificationService** - processes workouts and meals into XP + achievement unlocks

---

## Session 2 - Personalisation + Focus + Calendar + Evening Check-in

### What
Extended HealthKit to pull deeper metrics, added GitHub integration, Calendar (EventKit), focus block timer, evening check-in flow, and wired everything into a central `ApexContext` passed to all AI calls.

### Why
The AI felt generic - it didn't actually know anything real about the user. Needed all available data piped into every AI request so responses reference actual numbers.

### New HealthKit metrics
Added to `HealthKitService`:
- `vo2Max` - programmatic unit only (`HKUnit.literUnit(with: .milli).unitDivided(by: ...)`) - the string form `"ml/kg/min"` crashes at runtime
- `weight`, `respiratoryRate`, `mindfulMinutes`
- 7-day trends: `weeklyAvgSleep`, `weeklyAvgHRV`, `weeklyAvgActiveCalories`, `weeklyWorkoutCount`

### ApexContext
Created `ApexContext` struct in `ClaudeService.swift` - a 30+ field data bundle assembled fresh on every AI call. Passed to `chat()`, `generateDailyPlan()`. Includes health, recovery, training history, focus projects, nutrition, calendar events, GitHub commits.

### New models
- **`FocusSession`** - logged when a focus timer stops (project name, category, duration, timestamps)
- **`EveningCheckIn`** - mood rating, accomplishments text, AI-generated summary + tomorrow priority

### New services
- **`CalendarService`** - EventKit, `requestFullAccessToEvents()` (iOS 17+), fetches today's events with time ranges
- **`GitHubService`** - hits GitHub public events API, counts today's commits by repo
- **`FocusTimerService`** - `@Observable` timer with start/stop, returns result tuple on stop

### New views
- **`FocusTimerCard`** - in Today tab; shows active projects as chips, tap to select, tap again to start. Running state shows HH:MM:SS + Stop button. Completed sessions listed below.
- **`EveningCheckInView`** - 3-step TabView (mood → accomplishments → AI summary). Triggers automatically when hour ≥ 19 and today's check-in isn't done yet.

### Today tab redesign
Layout (top → bottom): header → AI daily plan (time blocks) → activity rings → recovery card → FocusTimerCard → calendar events → recent workouts → nutrition

Daily plan rendered as a visual timeline - JSON array from Gemini parsed into `PlanBlock` structs with icon + color per category (morning/workout/nutrition/focus/evening).

### Bugs fixed
- `rocket.fill` SF Symbol doesn't exist on all device sets → changed `ProjectCategory.startup` to `flame.fill`
- `HKStatisticsOptions.mostRecent` typo in HealthKitService (file corruption) → fixed to `.discreteMostRecent`
- Disk 100% full causing file timeouts → cleared VSCode/Arc/Siri/Homebrew caches (~2.9 GB freed)

---

## Session 3 - Workout Import Time Fix + Delete via Context Menu

### What
- Workout import from Apple Watch now uses the Watch workout's actual start time (was showing current time)
- Workout and meal delete now works via long-press context menu

### Why (import time bug)
Two compounding bugs:
1. `GymWorkoutView` had no `prefillSession` parameter - so imported session data was ignored
2. `WorkoutsView` used `lastImportedSession()` which queried `@Query` workouts - but `@Query` doesn't update synchronously after `context.insert()`, causing a timing race where the prefill session was always `nil`

### Fix
Replaced `lastImportedSession()` with `@State private var importedSession: WorkoutSession?`. After `context.insert(session)`, immediately set `importedSession = session` and pass it explicitly to the sheet. No query timing dependency.

### Why (delete not working)
`.swipeActions` only works inside a `List`. The app uses `ScrollView + ForEach` for the Whoop-style card layout. Swipe gestures are silently ignored in this context.

### Fix
Replaced all `.swipeActions` with `.contextMenu` (long-press) on workout and meal rows. Same `context.delete()` call, different gesture.

---

## Session 4 - Workout Schedule + Planned vs Actual

### What
Weekly training template with per-day planned workout types, tracked against what was actually logged.

### Why
User wanted to see "when I was supposed to play and when I actually did" - a planned vs actual view for the whole week.

### Model
**`WorkoutScheduleEntry`** (SwiftData `@Model`):
- `dayOfWeek: Int` - Calendar weekday (1=Sun, 2=Mon … 7=Sat)
- `workoutTypeRaw: String` - stored as raw value, exposed as `workoutType: WorkoutType` computed property
- `isEnabled: Bool`

One entry per day+type combination. Toggling adds/removes entries rather than updating a flag.

### Views
- **`WorkoutScheduleEditorView`** - sheet with Mon–Sun rows, all workout types as tappable chips. Tap to add/remove a type from that day.
- **Weekly Schedule section in `WorkoutsView`** - shows the current Mon–Sun week. Each day row has: plan pills (outline), done pills (filled), and a status icon:
  - ✅ green = all planned types completed
  - ⚠️ yellow = did something but not everything planned
  - ❌ red = past day, planned but nothing done
  - dotted circle = future day, not yet scheduled

---

## Session 5 - Objective AI Coach

### What
Overhauled the Coach tab from a generic chat into a strict, data-driven performance coach that pushes back on bad decisions using actual numbers.

### Why
The old coach just said "be data-driven" in its system prompt but had no real teeth. User wanted: "if I ask if I can have an ice cream, it thinks very objectively and tells me, not just listens to me."

### System prompt overhaul (`ClaudeService.chat()`)
Core philosophy baked into the prompt:
- Never agree with a bad decision just because the user asked nicely
- Always cite specific numbers from their data
- Food decisions: check calories remaining + protein target first
- Workout skip requests: check HRV vs 7-day avg, sleep score, streak, scheduled plan - say no if data supports training
- If HRV ≥ 7-day avg AND sleep score ≥ 65, there's no objective reason to skip a planned workout
- No filler openers ("Great question!"), lead with the answer

### New ApexContext fields
- `calorieTarget` - `weight × 33` (a rough rule of thumb, not Mifflin-St Jeor)
- `proteinTarget` - `weight × 1.8g` (athlete standard)
- `proteinGrams`, `carbsGrams`, `fatGrams` - summed from today's MealEntry records
- `scheduledWorkoutsToday` - from WorkoutScheduleEntry for today's weekday
- `completedWorkoutsToday` - WorkoutSession records for today
- `weeklyMissedWorkouts` - count of past scheduled entries with no matching logged session
- `currentStreak` - from UserProfile
- `xpToday` - sum of xpEarned on today's workout sessions

### Coach Stance indicator
Computed from objective data, shown as a banner above the chat:

| Stance | Condition |
|---|---|
| 🔥 Full Send | HRV ≥ avg AND sleep ≥ 65 AND energy ≥ 4 |
| ⚡ Measured | 2 of 3 good |
| 🍃 Recovery | 1 of 3 good |
| 🌙 Rest Day | All indicators poor |

Live chips in the banner show "kcal left" and "protein left" for the day.

### Quick prompts updated
Old generic prompts replaced with questions that showcase objective coaching:
- "Can I have ice cream tonight?"
- "Should I skip today's workout?"
- "Am I overtraining this week?"
- "What should I eat right now?"
- "Is my recovery good enough to push hard today?"

---

## Session 6 - Streak Protection Notifications

### What
Local notification at 8pm if nothing's been logged yet, or if an active workout/meal streak is about to break.

### Why
Streaks were passive - you only found out you broke one after the fact. Needed the app to nudge before midnight instead.

### New service
**`NotificationService`** (`Services/NotificationService.swift`) - `@Observable`, no new SwiftData model:
- `requestAuthorization()` - local notification permission
- `scheduleReminderIfNeeded(profile:)` - cancels any pending reminder, then checks `lastWorkoutDate`/`lastMealDate` against today. Schedules a single 8pm notification (or ~60s out if already past 8pm) if either streak is active and unlogged today, or if nothing's been logged at all. Message text adapts to what's actually at risk.
- `cancelReminder()` - removes the pending request

### Wiring
- `GamificationService` owns a `NotificationService` and calls `cancelReminder()` at the end of `processWorkout`/`processMeal` - no point warning about something just logged
- `ContentView` requests authorization on launch (`.task`) and reschedules via `scenePhase == .background` so the reminder content is always evaluated against current streak state

---

## Session 7 - Muscle Group Tracker

### What
Recovery tracking per muscle group in the Workouts tab: last-trained date, a recovery status, and a "consider training X today" suggestion.

### Why
`GymExercise` already tagged every logged exercise with a `MuscleGroup` - that data just wasn't surfaced anywhere. Wanted gaps to be visible ("haven't done legs in 8 days") without adding a new model.

### New file
**`Utils/MuscleGroupTracker.swift`** - pure logic, no SwiftData model:
- `Status` - muscle group + last-trained date, derives `daysSinceTrained` and a `RecoveryLevel`
- `RecoveryLevel` - `.restingToday` (0-1d) → `.recovering` (2-4d) → `.neglected` (5-9d) → `.stale` (10d+ or never), each with a label + color
- `statuses(from:)` - scans gym `WorkoutSession.gymExercises`, takes the max date per muscle group, returns all 7 tracked groups sorted most-neglected first
- `suggestion(from:)` - first `.neglected`/`.stale` group, or nil if everything's been covered recently

### UI
New "Muscle Recovery" section in `WorkoutsView`, above the weekly schedule - only shown once at least one gym workout exists. Suggestion banner + full per-muscle-group list with color-coded gap text.

---

## Session 8 - Muscle Heatmap

### What
"Muscles Worked" screen (Progress tab → Muscles Worked) - a front/back body figure colored by sets logged per muscle group, with a time range picker (This Week / Last 30 Days / Since Start).

### Why
Inspired by a similar heatmap in another fitness app the user came across. Wanted set-volume, not just recovery-gap, visible directly on a body.

### Simplification vs. the reference
The reference app used a fully anatomical illustration with separately-colored quads/hamstrings/calves/traps/lats/forearms. Our `MuscleGroup` enum only has 7 broad tracked groups (chest, back, legs, shoulders, biceps, triceps, core) - extending it to finer regions would mean re-tagging every exercise in `ExerciseDatabase`. Went with a stylized figure built from simple shapes (capsules/rounded rects) where the whole leg region shares one color and forearms aren't split out from the bicep/tricep capsule. Good enough for a functional v1 - a real illustration is a design-pass candidate.

### New/changed files
- **`Utils/MuscleGroupTracker.swift`** - added `TimeRange` enum, `setCounts(from:range:)` (sums `GymExercise.sets` per muscle group within the range), and `heatColor(sets:)` (lerps between a muted cool color and `ApexColor.danger`, capped at 10 sets)
- **`Utils/Extensions.swift`** - added `Color.lerp(_:_:_:)`, a UIColor-based RGB interpolation helper
- **`Views/Progress/MuscleHeatmapView.swift`** - new screen: two `BodyFigureView`s (front/back) built from positioned shapes, a range menu, a gradient legend, and a per-group sets breakdown list
- **`Views/Progress/ProgressView.swift`** - new "Muscles Worked" nav link above the Achievements preview

---

## Session 9 - Publish readiness

- Added MIT license, app icon, privacy manifest, local network and launch screen entries; removed the unused Health write string.
- Gemini key moved from the URL to a request header. Gemini calls require an explicit opt-in toggle in Settings. Offline, quota and Health failures show messages.
- 7 and 30 day streak bonuses are awarded. The old sleepWeek achievement became "Week of Mornings" (7 completed check-ins in a row).
- AI context says "not reported" when there is no check-in instead of a default energy of 3.
- Ollama requests now add 1,200 tokens of headroom for reasoning models. Without it `gpt-oss:20b` returned an empty reply at the 300 token meal limit.
- API key moved from UserDefaults to the Keychain, with a one-time migration of an existing key.
- Added PRIVACY.md. Removed three XP constants nothing used.
- Simulator run with Health denied showed zeros as real values and a Low recovery score. Fixed: No data, Unknown score, neutral advice. Also fixed "How was today, ?" for a user with no name.
- Health permission list was missing exercise minutes (read as 0 even with data); added it and a test.
- Found from simulator screenshots and fixed: the Nutrition Snap a Meal button wrapped its XP label one character per line; the Coach banner said Measured with no data (now No Data until a sleep or HRV reading exists). Both checked on screen, no unit test.
- Redesign (bold athletic, one blue accent, light and dark following the system): adaptive color tokens in `ApexColor`, heavy condensed titles and numbers, tracked uppercase labels, full-width section cards, blue heatmap scale, Snap a Meal uses the accent. Checked on screen in both modes; the muscle figure is still placeholder art.
- Replaced the capsule muscle figure with an original anatomical figure (pure CoreGraphics shapes, front and back).
- Heatmap scale is now blue to red; 0 sets stays neutral.
- AI providers: Gemini, OpenAI, Claude and Local, each with its own key, model and consent. One request builder and parser per provider, tested offline.
- Today is now a dashboard (next-up hero with a snapping plan carousel, quick actions, tiles that open sheets). Motion rules used: feedback is immediate, springs can be interrupted, Reduce Motion is respected, haptics only on selection. Other tabs still use the older list layout.
- A user got a 404 after adding a Gemini key and the Key saved label never changed. Added: provider error text shown in errors, a Test connection button, honest key status (Not saved yet, then Key and model updated), and an automatic model list: after a key is saved Model becomes a picker of what the key can use (free text only as a fallback). I could not reproduce the 404 without a key; Google's own pages disagree on when gemini-2.5-flash retires.
- Workouts redesigned in the dashboard style: week strip with day sheets, Train next card, last four sessions. Checked on screen in dark and light with a temporary seeded plan (removed). Nutrition, Progress and Coach still use the older layout.
- Nutrition redesigned: 7-day calorie strip, big total with a macro split bar, two log buttons. Seen in dark mode with temporarily seeded meals (removed); not seen in light mode. Progress and Coach still use the older layout.
- Progress redesigned: level hero, 14-day active strip, tiles for streaks, muscles and achievements. Seen in dark mode only. Coach still uses the older layout.
- Coach redesigned: readiness card at the top of the chat, question chips above the input. Seen in dark mode only; the chat bubbles themselves are unchanged and I have not seen a real reply. All five tabs now use the dashboard style.
- 40 unit tests on the logic layer. Still unverified: anything needing HealthKit data, a key, or a device.

---

## Session 10 - Coach Memory

### What
The coach now remembers you between conversations: your goals, lasting notes (injuries, limits, preferences) and what you talked about on earlier days.

### Why
Every chat started from zero. The coach knew today's numbers but not that you were training for something, had a sore knee, or asked the same "can I skip legs?" question two days ago.

### How it works
- **Saved chat** - new `CoachMessageRecord` model. Every question and reply is stored on device. Opening the Coach tab reloads today's conversation. Earlier days are not shown on screen; they go into the prompt as a recap.
- **Goals and notes** - new `CoachMemory` model (`goal` or `note`, text, date, whether the coach or the user added it).
- **How the coach saves something** - the system prompt asks the model to end a reply with `[remember goal: ...]` or `[remember note: ...]` when you state something lasting that isn't saved yet (at most one per reply). The app strips that line, saves it (skipping duplicates, ignoring case and punctuation) and shows a "Saved goal: ..." chip under the reply. No extra AI call.
- **What goes into each coach request** (`CoachMemoryEngine.promptSection`): up to 25 memories, goals first then newest notes, and one line per exchange for the last 3 days that had a chat (question up to 120 characters, the first sentence of the reply up to 160, at most 4 exchanges a day). Only today's messages are sent as real chat turns, capped at 20.
- **Coach Memory sheet** - brain button on the Coach tab, or the "Remembers ..." strip. Add a goal or note yourself, swipe to forget one, forget past chats, or forget everything.

### Also fixed
- "Coach offline" error bubbles used to be sent back to the model as if the coach had said them. They are now shown but never saved or sent. A question whose reply failed is merged into the next question so turns still alternate (some providers reject two user turns in a row).

### Tests
8 new unit tests: tag parsing and stripping, untagged replies unchanged, duplicate check, empty prompt with nothing saved, goals-first and the 25 cap, the 3-day recap (today and older days left out), today's turns capped and alternating, and a SwiftData round trip of both models. 48 of 48 pass on the iOS 18.0 simulator (ad-hoc signed).

Seen on the simulator: the brain button, the Coach Memory sheet, adding a goal by hand (it appears under Goals as "Added by you"), and the "Remembers 1 goal" strip on the Coach tab.

### Not checked
No chat message was sent (no key in the simulator), so saved chats and the saved chip have not been seen with a real reply. Whether real models actually emit the `[remember ...]` line reliably. That needs a real key. If a model writes it slightly differently (for example without brackets) it will show in the reply and not be saved.

---

## Session 11 - Tennis Trends

### What
A Tennis Trends screen (Progress tab card, or "Tennis trends" in the Workouts Recent header): this week's hours, a week streak, overall win rate, recent average heart rate, hours per week for 12 weeks, average heart rate per week, win rate by month for 6 months, most practiced drills, drills not practiced in 3 weeks, and a record against each opponent with the latest session note.

### How it works
- Pure logic in `Utils/TennisTrends.swift`, working on plain `Entry` values so it is tested without SwiftData. No new model; it reads `WorkoutSession` and its `TennisDetails`.
- A session is a match only when a score was logged. Sets decide it, games only when no sets were logged; equal is a draw. Drill-only sessions are not matches.
- Week streak counts back from this week; not having played yet this week does not break it.
- Opponents are matched ignoring case and extra spaces. The note shown is from the newest session against them that has notes.
- Charts use Swift Charts.

### Not possible yet
"Weakest drills" from the idea list: the app doesn't rate drills, so the screen shows drills you have stopped practicing instead. A per-drill rating in the tennis log would make this possible.

### Tests
7 new unit tests with a fixed calendar (match result rules, record and win rate, weekly buckets and heart rate mean, week streak, monthly win rate, drills counted once per session and stale drills, opponent grouping and notes). 55 of 55 pass on the iOS 18.0 simulator (ad-hoc signed).

Seen on the simulator in dark and light with 10 temporary sample sessions (removed afterwards); every number checked against the sample data. Two chart bugs found that way and fixed: the last heart rate point sat outside the plot, and a 100% win rate label ran into the card header. Installed on the iPhone; not yet seen with real sessions.

---

## Session 12 - Plan updates from your info

### What
Today's plan stays read-only, but it now follows what you tell Apex about yourself. Goals, notes (injuries, one-off appointments) and your weekly schedule feed the plan, and the plan rebuilds itself when that info changes.

### Why
The plan never saw Coach Memory or the weekly schedule, and chat about the plan was saved onto it but never read back. Telling the app "furniture shopping at 13:30 today" or "tennis weekdays at 11:30 from Wednesday" changed nothing.

### How it works
- **What the plan is built from** (`PlanUpdateEngine.inputLines`): goals and notes that apply today plus today's scheduled sessions (with time), one line each. They go into the plan request as an "ABOUT THE ATHLETE" section, with a rule to put timed commitments at their time and respect injuries.
- **Rebuild on change** - `DailyPlan.infoKeys` stores the lines a plan was built from. When Today appears, or the info changes, and they differ, the plan is rebuilt automatically. The request includes the previous plan and the time now so earlier items stay the same. The card shows "Adjusted for: ..." (what is new, or what was removed). A failed rebuild keeps the old plan on screen, says why, and isn't retried for the same info. No plan yet means no automatic call; you still tap Generate.
- **Dated notes** - `CoachMemory.validFrom/validUntil`. The coach writes `[remember note for YYYY-MM-DD: ...]` (one day), `until` or `from`. The prompt now tells it today's date. One-day notes disappear on their own the next day. In the Coach Memory sheet, notes have an "Only today" switch.
- **Schedule from chat** - `WorkoutScheduleEntry` gets an optional `startMinutes`, `startsOn` and `addedByCoach`. The coach writes `[schedule tennis: mon tue wed thu fri 11:30 from 2026-11-18]`. The app updates or adds those days and shows a chip, and sessions starting later don't count until their start date (week strip, missed count, plan). The sessions appear under "Weekly schedule from chat" in Coach Memory, where you can swipe to remove them. To drop a session, the coach tells you to use Edit plan.
- **"Something changed? Tell Apex"** on the plan card opens Coach Memory.
- Removed the old unused `userModifications` append in the coach chat.

### Tests
10 new unit tests: dated note tags, one-day notes active and then expired (and left out of the prompt), schedule tag parsing and hiding, day forms (weekdays, ranges, wrap, names), entries waiting for their start date, stable input lines and the prompt section, when a rebuild runs, the "Adjusted for" text, the date in the save instructions, and a SwiftData round trip of the new fields. 58 of 58 pass on the iOS 18.0 simulator (ad-hoc signed).

### Not checked
Not seen on screen yet, and no real model has been asked to emit the new `[remember note for ...]` and `[schedule ...]` lines. If a model writes them differently, they show in the reply and aren't saved.

---

## Session 13 - Weekly coach review

### What
A look back at each week (Monday to Sunday): the numbers, a short review from the coach, and up to two schedule changes for next week that you can accept.

### Why
Coach memory, tennis trends and plan updates each look at one day or one chart. Nothing pulled the week together or asked "did you do what you planned, and what should change?"

### How it works
- **Which week** (`WeeklyReviewEngine.reviewWeekStart`): on Sunday, the week ending today; any other day, the last full week. Weeks always start on Monday.
- **The numbers** are worked out on device, so they show without an AI key: scheduled sessions done against due (a session counts for the slot of its type on that day; today's slot counts only once done), missed sessions by day, unscheduled sessions, sessions and minutes against the week before, tennis match record and drills not practiced in three weeks, morning check-ins with average sleep score and energy, and your saved goals.
- **The coach's review** is written when you tap "Write my review" (Rewrite replaces it). The request holds only those numbers, plus the Watch's 7-day sleep and HRV averages when the review covers the week ending today. The model may end with up to two `[schedule ...]` lines starting next Monday (today, on a Monday). A suggestion accepted later starts on the day you accept it, so days already gone never turn into missed sessions. They are hidden from the text and shown as suggestions; nothing changes until you tap Accept, which adds the session to your weekly schedule (the same code the coach uses from chat, `WorkoutScheduleEntry.apply`). A suggestion can only add a session or set its time, never remove one.
- **Where**: Progress, Weekly review. Today shows a "Your week in review" banner on Sunday from 18:00 and on Monday until that week's review is written. A weekly reminder fires Sunday at 18:00 (only if notifications are allowed).
- **Coach chat** gets the last review and the changes you accepted for two weeks from the reviewed Monday, so it can hold you to them.
- New `WeeklyReview` model (week, text, suggestions, accepted).

### Tests
11 new unit tests: which week on Sunday, Monday, Wednesday and Saturday; when the banner shows; planned, done, missed and extra (with a slot that starts later in the week); today's session counted once done; a past week counting every day; tennis, stale drills, check-in averages and goals; the data block; parsing the reply (unknown types dropped, at most two, memory lines hidden); next Monday in the prompt; the coach section and when it stops; accepting a suggestion with SwiftData. 76 of 76 pass on the iOS 18.0 simulator (ad-hoc signed).

Seen on the simulator with no data, dark and light: the Weekly review row on Progress and the Weekly Review screen (Mon 9 to Sun 15 Nov, empty numbers, Write my review button).

### Not checked
No review has been written by a real model yet, so the wording and whether models emit the `[schedule ...]` lines, and the Accept buttons, have not been seen. Not seen with real logged weeks. The Sunday reminder has not fired.

---

## Session 14 - Check off plan items

### What
Tap an item of Today's plan to mark it done. Each item is worth 10 XP; finishing all of them adds 50 and counts toward a plan streak.

### Why
Finishing the plan earned nothing (a known gap since Session 9). The plan stays read-only: checking an item off marks what you did, it does not change what Apex planned.

### How it works
- `PlanProgress` (pure logic): an item's key is its time plus its text with case and punctuation ignored. XP is 10 per done item plus 50 when every item is done. Unchecking gives the XP back (bonus included), so tapping on and off earns nothing.
- Tap a chip, or Done on Next up. Done chips show a check and strikethrough. Next up skips done items and only moves forward: an earlier item left open stays in the strip (tap it if you did it) but never becomes Next up again, and when nothing is left ahead the card says so; when all are done the card shows Plan complete with the day's XP and streak. A line under the chips shows "3 of 8 done · +30 XP · 2-day plan streak". Haptics on each tap and on finishing.
- An automatic rebuild or Refresh keeps items checked when the new plan still has them (earlier items are kept by the rebuild rules) and settles XP up or down to match.
- `DailyPlan.doneKeys`; `UserProfile.planStreak` and `lastPlanCompletedDate`. The streak grows once per day and is shown as lapsed after a full day without a finished plan. New achievement Plan Keeper: finish the plan 7 days in a row.
- The floating XP animation now runs on every award, not only when the amount differs from the last one.

### Tests
9 new unit tests: keys, XP with the bonus, on and off nets zero, the bonus only on the last item and given back, unknown keys, carrying over on a rebuild, Next up skipping done items and never moving back, the plan streak, and toggling through `GamificationService` with SwiftData. 85 of 85 pass on the iOS 18.0 simulator (ad-hoc signed).

### Not checked
Not seen on screen: the simulator has no plan and its saved Gemini key is rejected, so no plan could be generated.

---

## Session 15 - The weekly review adjusts next week

### What
Writing the weekly review now changes next week by itself. The coach's schedule changes go straight into your weekly schedule, and a one-line focus for the week becomes a Coach Memory note that every daily plan that week is built around.

### Why
Before, the review only suggested changes and nothing happened until you tapped Accept on each one, and the daily plans never heard about the review at all. Tennis trends and Coach Memory notes (injuries, limits) were not in the review either.

### How it works
- The review request now also gets your Coach Memory notes (expired ones and old weekly focuses left out) and your tennis minutes for the reviewed week and the three before.
- The model ends with up to two `[schedule ...]` lines as before, plus one `[focus: ...]` line. Both are hidden from the text.
- Each schedule change is applied when the review is saved (`WorkoutScheduleEntry.apply`, which now returns how each touched day looked before). The review stores that in `WeeklyReview.undoData`, and each change row has Undo, which puts the schedule back (`WorkoutScheduleEntry.restore`: a day that was new is deleted, an existing one gets its old settings). An undone change shows Apply.
- The focus is saved as a note "Weekly focus: ..." valid Monday to Sunday of next week (`WeeklyReviewEngine.focusNote`), so it is in each of those days' plan inputs and an existing plan rebuilds around it. Forget it in Coach Memory.
- Rewrite undoes the old review's changes and removes its focus note before applying the new ones, so they never stack.
- `WeeklyReview.focus` and `undoData` are new optional fields (lightweight migration). Coach chat now says "Applied to their week" for the review's changes.

### Tests
3 new tests (notes and tennis weeks in the request, the focus line and its one-week note in the plan inputs, Undo restoring the schedule with SwiftData), and the demo review now carries a focus line too. 110 of 110 pass on an iOS 27.2 simulator (ad-hoc signed), after merging the small fixes and demo mode.

### Seen on screen
With a stand-in coach reply (no real model, no data): the review screen shows "Next week, adjusted" with the focus and "Gym Wed at 18:00 from Mon 14 Dec, Added, Undo"; the Weekly Schedule shows Gym on Wednesday at 18:00; after Rewrite there was still one Wednesday gym and one focus note. Undo was not tapped on screen (covered by the test). No real Gemini reply yet, so whether the model writes the focus line reliably is unknown.

---

## Session 16 - First launch check-in

### What
On a new install the morning check-in's project step looked required: it said "add one below" and the only way on was "Lock in focus". It never actually blocked, but nothing said so. With no project picked the button now reads "Skip for now", and the empty text says you can skip.

The finished check-in is now saved right away. It used to wait for SwiftData's autosave, so closing the app soon after finishing could lose it and show the check-in again.

### Tests
110 of 110 pass on an iOS 27.2 simulator (ad-hoc signed). No new unit test. Seen on a fresh install: skipped the project step, finished, killed the app a second later, and the check-in was already in the database.

---

## Session 17 - Daily loop fixes

### What
- **Coming back on a new day works like a launch.** The check-in and the Health, calendar and GitHub refresh only ran at launch, so an app left in memory overnight showed yesterday's sleep and no check-in. Now they run whenever Apex comes back to the screen (the refresh at most every 15 minutes, or at once on a new day). Nutrition moves to today too.
- **The projects you pick in the check-in are saved to it.** They were dropped, so the daily plan and the coach never saw your focus.
- **Focus time counts while the phone is locked.** The timer counted ticks, which iOS stops in the background. It now measures from the start time, and a session survives iOS closing the app. A session left running is cut off at 8 hours.

### Also changed
- No morning check-in before 4am, so opening Apex after midnight doesn't use up the new day's.
- When both check-ins are due, the evening one follows the morning one instead of racing it.
- Stand hours go back to 0 on a new day until Health has a summary.
- The start time of a focus session is when it started, not when it was stopped.

### Tests
6 new tests in `DailyLoopTests`. 116 of 116 pass on an iOS 27.2 simulator (ad-hoc signed).

### Seen on screen
Fresh install on the simulator: a project picked in the check-in was in the saved row. A focus session kept the right time through 2 minutes in Settings, and through closing and reopening the app. Not seen: the check-in and refresh after a real night, real Health data, and the evening check-in following the morning one.

---

## Session 18 - Workout tracking, sprint 1

### What
A training plan now lives in Apex. Today's session shows on Today and Workouts with weights filled in, each set is logged and saved as you go, past sessions show set by set, and the plan's daily targets and meals are on Nutrition.

### Approach
- The plan is a JSON file at `private/TrainingPlan.json` (gitignored). A build step copies it into the app, so nothing personal is in this public repository. A build without the file has no plan and works as before.
- A session in progress is a draft saved on every tap. It becomes a workout only when finished, with only the ticked sets.
- A weight starts from the plan's value for that date, else what you lifted last time, else the plan's starting weight.

### Alternatives
| Option | For | Against |
|---|---|---|
| Templates that prefill the old form | Quickest | No set by set log, no dated plan |
| **A plan in the app (chosen)** | Every set kept, exact, works offline | More to build |
| Let the AI coach run the plan | Flexible | Can get weights wrong, needs a key and internet |

For storage, sets are kept as JSON on the exercise (as tennis details already are) rather than a new model, which keeps the data migration to two optional fields.

### Flow
```mermaid
flowchart LR
  F[private plan file] --> P[TrainingPlan]
  P --> C[Today's session card]
  C -->|Start| D[Draft, saved on every tap]
  D -->|Finish| W[Workout with each set]
  W -->|last weight| C
```

### Also fixed
- A gym or tennis workout could be lost if the app was closed right after saving. Both now save at once.
- Days before the plan was added showed as missed.

### Tests
123 of 123 pass on a fresh iOS simulator. The new build was installed over the previous one and the old data was still there. On the simulator: started a session early, changed a weight, ticked sets, killed the app, resumed and finished.

### Not checked
The card on an actual training day, real Health data, and a real phone.

---

## Session 19 - Workout tracking, sprint 2

### What
Apex now works out the next weight for each lift, shows what you did last time, times interval rounds and rests, and lets past gym sessions be edited.

### Approach
- The rules are plain code (`Progression`), worked out from the logged sets. Every planned set and rep done: up one step (2.5 kg unless the plan says otherwise). A rep missed: back to the previous weight. A set left out: same weight.
- Each log now keeps what was planned (optional, so older sessions still load). Older ones are compared with today's planned reps.
- A weight the plan fixes for a date wins over the rules. If a machine lacks the suggested step, you type what you used and the next one builds from that.
- Interval rounds can grow by one a week up to a cap, set in the private plan. This follows the calendar, so a missed week still adds a round.
- The rest timer starts when a set is ticked (90 seconds, adjustable) and sends a notification if the app is in the background.

### Alternatives
| Option | For | Against |
|---|---|---|
| **Rules in code (chosen)** | Same answer every time, offline, testable | Only follows the written rules |
| Let the AI coach pick weights | Could weigh sleep and soreness | Can get weights wrong, needs a key and internet |
| Store a "next weight" per exercise | Simple to read | Goes stale when a past session is edited |

### Flow
```mermaid
flowchart LR
  W[Saved sessions] --> R[Progression rules]
  P[Plan: reps, step, dated weights] --> R
  R --> D[Today's draft, with the reason shown]
  D -->|tick a set| T[Rest timer]
  D -->|Finish| W
  W -->|Edit| W
```

### Tests
130 of 130 pass on an iOS simulator. The new build was installed over the previous one and old sessions and XP were still there. On the simulator: last time and reason lines, rest timer with +15, -15 and Skip, two interval rounds then Stop, and editing a past set changed the next suggestion.

### Not checked
A real phone, the rest-over notification, vibration, a full 8-round run and dark mode. Four AI consent and key tests fail on a simulator left in demo mode and pass on a fresh one.

---

## Session 20 - Workout tracking, sprint 3

### What
Planned sessions can be moved or skipped, a tournament week eases the training, Apple Watch workouts join the sessions logged in Apex, and the workout streak no longer breaks on rest days.

### Approach
- "Move or skip sessions" sits under today's card. Changes are stored apart from the plan, so each can be put back. A moved session keeps its identity, so its history and next weights still follow it. Saturday stays on by default and is skipped by hand on match weekends.
- Starting a session early and finishing it counts as moving it.
- Tournament week: half the sets (rounded up) and no intervals from six days before the first match to that Sunday. No leg work on the two days before the match or on the day.
- A gym or tennis session logged in Apex and a Watch workout of the same type on the same day become one, closest start times first. The logged sets stay; the Watch adds time, heart rate and calories. An untouched imported copy is removed and its XP taken back.
- The streak counts days trained. It ends when a planned day is missed, or after six days off. With no weekly schedule, after two.

### Alternatives
| Option | For | Against |
|---|---|---|
| **Changes stored beside the plan (chosen)** | Undo anytime, plan file stays as written | One more thing to apply when reading the plan |
| Edit the plan itself | Simple to read back | A mistake is hard to undo, and a rebuild brings the old plan back |
| **Streak ends on a missed planned day (chosen)** | Rest days are free, matches the plan | A rained-off tennis day needs skipping |
| Allow any gap of up to two days | Forgiving, easy to explain | Half the sessions could be missed and the streak would stand |
| **Match the Watch by day and type (chosen)** | Works when sets are logged late | Two same-type workouts in a day join only the nearest |
| Match by overlapping times | Stricter | Misses sessions typed in afterwards |

### Flow
```mermaid
flowchart LR
  P[Plan] --> C[Moves, skips, tournament]
  C --> D[Today's session and week row]
  D -->|Finish| W[Saved workout]
  H[Apple Watch] -->|same day and type| W
  W --> S[Streak]
  C --> S
```

### Tests
133 of 133 pass on a fresh iOS simulator. The build installed over the previous one kept the data. On the simulator: move and move back, skip and put back, and a tournament week with half the sets and no intervals. Three tests of the old day-by-day streak were replaced.

### Not checked
Apple Watch matching with real Health data, the leg-work limit and the rest-day streak on screen, and a real phone.

---

## Session 21 - AI picks the weights

### What
On a gym day the AI chooses each lift's weight and says why in one line. After each weighted lift Apex asks how it felt: Easy, Right or Hard.

### Approach
- The AI sees the last six times each lift was done, effort, plan rules, goals and notes, sleep, recovery, body weight, and tennis before and after the day. It never gets a name, meals, calendar or chats.
- It picks from a short list: the current weight, one or two steps down, or one step up if every rep was hit. Anything else in the answer is ignored for that lift and the plan's rule is used, and the app says which one decided.
- It runs when Apex opens on a gym day, after the morning check-in and sleep data, and is saved for a gym with no signal. Start waits up to 10 seconds if there is no answer yet.
- A new note, a different energy level, a tournament change or an edited past session makes it choose again.
- First weights on a new lift, and weights the plan fixes for a date, are left alone.
- Claude Opus 5.6 is used when a Claude key is saved and sharing is on. Otherwise the selected provider does it, with Gemini 3.8 Flash on Gemini.

### Alternatives
| Option | For | Against |
|---|---|---|
| **AI chooses inside fixed limits (chosen)** | Uses sleep, tennis and effort, can't make a wild jump | Needs a key and a connection once that day |
| Rules only | Free, always the same | Sees only reps |
| AI with no limits | Most freedom | One bad answer could mean an unsafe weight |
| **Claude Opus 5.6 (chosen)** | Strongest general model of those compared | A few dollars a month, needs its own key |
| Gemini 3.8 Flash | May already be set up | Free tier data can be used by Google |
| Model on a home PC | Private and free | Weaker, home network only |

### Flow
```mermaid
flowchart LR
  O[Apex opens on a gym day] --> Q[Ask the AI]
  Q --> K{Weight on the list?}
  K -->|yes| P[AI pick and reason]
  K -->|no, or no answer| R[Plan's rule]
  P --> S[Session]
  R --> S
  S --> E[Sets and effort]
  E --> Q
```

### Tests
145 pass on the iOS simulator. One more asks the real model about nine made-up cases and is skipped without a key.

### Not checked
The new screens, a real answer from Claude, and a real phone.

---

## Session 22 - Sign in with GitHub

### What
Settings has a Sign in with GitHub button in place of the username box. Apex counts the signed-in account's real commits today, private repositories included.

### Approach
- A GitHub App with read-only access to repository contents, signed in through the browser with PKCE.
- The client ID and secret are in `private/GitHub.json`, copied into the app at build and never committed. The token is in the Keychain and renews itself.
- Commits are counted once each, across all branches of the repositories pushed to since midnight.

### Alternatives
| Option | For | Against |
|---|---|---|
| **Browser sign-in (chosen)** | Works like other apps | The secret is inside the built app, so revisit before sharing it |
| Device code | No secret | Copy and paste a code, and GitHub advises against it for phone apps |
| Pasted token | Simplest | Made and renewed by hand |
| **GitHub App (chosen)** | Can be read-only | Has to be installed on the account |
| OAuth App | Quicker to register | Private repositories need full write access |

### Flow
```mermaid
flowchart LR
  T[Tap Sign in] --> B[GitHub page in the browser]
  B --> C[Code back to apex://github-callback]
  C --> K[Token saved in Keychain]
  K --> N[Today's commits]
  N --> A[Coach context]
```

### Tests
148 ran on the iOS simulator. Two failed because the simulator had demo mode on; they now turn it off themselves and pass. One live AI test is skipped without a key. The sign-in button opens GitHub's page in the simulator.

### Not checked
The commit count against GitHub's own numbers. Sign-in itself worked on the iPhone on 2 January.

---

## Sleep times and goals before the Today plan

### What
Apex asks for your goals and usual wake and bed times (weekdays and weekends) before it plans a day. The plan starts at the wake time and winds down 30 minutes before bed. When Health has no sleep for last night, the morning check-in asks for it. Skipping leaves a reminder card on Today, and goals are checked again after 30 days.

### Approach
| Option | For | Against |
|---|---|---|
| **Ask in setup (chosen)** | Simple, and the times are what the person means | Typed once by hand |
| Read the Health sleep schedule | No typing | Found no way for an app to read it |
| Suggest from the last 14 nights | Less typing | Nothing to suggest without history |

### Flow
```mermaid
flowchart LR
  O[Open Apex] --> S{Setup done or skipped?}
  S -->|no| Q[Goals and sleep times]
  Q --> M[Morning check-in]
  S -->|yes| M
  M --> P[Plan between wake and bed]
```

### Tests
154 ran on the iOS 27.2 simulator (iPhone 18 Pro), 0 failed, 1 live AI test skipped. By hand: setup comes first on a fresh install, the check-in asks for last night's sleep, the demo plan runs 08:00 to 23:00 on a Saturday, Skip leaves the card, and an install upgraded from main keeps its plan and XP and sees setup.

### Not checked
A real iPhone, real Health sleep, a real AI provider, and the 30 day goals check on screen.

---

## Workout tracking, sprint 4

### What
- Progress has Lifts and bests: a chart, personal bests and history for each exercise.
- The coach and the daily plan see recent lifts and bests.
- Planned meals log with one tap.
- Nutrition has weigh-ins, a weight chart and the plan's calorie check: if weight is flat for two weeks or more, it offers 150 kcal less.
- Settings makes a backup file of what was logged.
- Fix: on assisted lifts, hitting every rep now means less help, not more.

### Approach
| Choice | Instead of | Why |
|---|---|---|
| Swift Charts | Hand-drawn charts | Built into iOS |
| Bests worked out from saved sets | A stored bests table | Editing a session corrects them |
| A short lift summary to the coach | Every logged set | Smaller request, less shared |
| Calorie cut offered, never below 1800 | Changing the target on its own | The person decides |
| Typed weigh-ins kept in Apex | Writing to Health | Apex only reads Health |
| Export only | Export and restore | Restore needs care with duplicates, not built yet |

### Flow
```mermaid
flowchart LR
  L[Logged sets] --> B[Charts and bests]
  L --> C[Coach and daily plan]
  H[Health weight] --> W[Weigh-ins]
  T[Typed weigh-in] --> W
  W --> K{Flat for 2 weeks?}
  K -->|yes| O[Offer 150 kcal less]
  M[Planned meal] -->|one tap| N[Meal log]
  L --> E[Backup file]
  N --> E
  W --> E
```

### Tests
172 pass on the iOS 27.2 simulator, 0 failed. The live AI weight test is skipped without a key.

### Not checked
None of the new screens, real Health weigh-ins, the share sheet and a real phone.

---

## Fixes after checking the screens, and food targets

### What
- The weight chart keeps 1 kg of room each side, permission prompts wait for setup, and lifts say "weight in kg".
- Automatic food targets use a weigh-in typed in the last 30 days before Health's weight, and take 500 kcal off for a "Lose fat" goal, never below 1800. Protein is unchanged. Your own or a plan's targets still win.

### Approach
| Option | For | Against |
|---|---|---|
| **Fixed 500 kcal off (chosen)** | Simple, about half a kilo a week | Same for everyone |
| A share of the estimate | Scales with size | Harder to explain |
| Height, age and sex formula | Closer estimate | Apex does not ask for them |

### Flow
```mermaid
flowchart LR
  C{Own or plan target?} -->|yes| T[Use it]
  C -->|no| W[Recent weigh-in, else Health weight] --> E[33 kcal per kg] --> G{Lose fat goal?}
  G -->|yes| L[500 less, floor 1800]
  G -->|no| S[As it is]
```

### Tests
175 pass on the iOS simulator, 0 failed, 1 live AI test skipped. Screens checked with made-up data before these fixes; the prompt timing, unit label and new targets were not checked on screen.

---

## Today's plan showing as raw code

### What
The phone showed the plan as cut-off JSON. It also invented a protein target and put workouts on a rest day.

### Approach
| Problem | Chosen | Alternative | Why |
|---|---|---|---|
| Reply cut off at 1024 tokens, thinking included | 8000 for cloud models | Ask for fewer items | The limit was the cause, and unused room costs nothing |
| Broken reply printed as is | Keep the whole items; never show or save unreadable data | Retry again | Works for plans already on the phone |
| Planner knew no targets or rest day | Send the daily targets and today's training plan | Filter its answer afterwards | It can't follow what it isn't told |

Items before the current time still stay as they were when a plan is rebuilt.

### Flow
```mermaid
flowchart LR
  I[Your info, targets, training day] --> M[AI reply]
  M --> P{Readable items?}
  P -->|yes| S[Show and save]
  P -->|no, but data| K[Keep the old plan, say so]
```

### Tests
178 tests on the iOS simulator: 177 passed, 1 skipped (live AI, no key).

### Not checked
The Today screen by eye, the real model and a real phone.

---

## Plan changes reaching the app

### What
A changed training plan now updates the weekly schedule, and Today's plan puts the gym session at its time.

### Approach
| Problem | Chosen | Alternative | Why |
|---|---|---|---|
| The schedule was copied from the plan only once | Update it when the plan's days change, leaving days you or the coach changed or removed | Edit it by hand | Works for every later plan and undoes nothing of yours |
| Older installs kept no copy of those days | Only fill a missing time and move a later start earlier | Rebuild the schedule | Can't tell a removed day from a new one |
| The planner got a session name but no time | Give it the day's gym time, else the plan's usual one | Add a schedule day for each dated session | One line, and the schedule stays weekly |
| A late session could be dropped after bedtime | Tell the planner a timed session stays at its time | Change the bedtime | The sleep times are still right |

Buttons for a run-down Saturday and for swapping intervals were left out: do less and log it.

### Flow
```mermaid
flowchart LR
  P[Plan days] --> C{Changed since last time?}
  C -->|yes| U{Day untouched by you?}
  U -->|yes| S[Update the schedule]
  U -->|no| K[Leave it]
  P --> L[Today's session and its time] --> A[Daily plan]
```

### Tests
182 tests on the iOS simulator: 181 passed, 1 skipped (live AI, no key). Installed on the iPhone.

### Not checked
Today's plan with a real model after these changes.

---

## Claude reply room and spend limit

### What
Claude replies now get the same extra room as the other providers, so thinking no longer eats a short answer.

### Approach
| Problem | Chosen | Alternative | Why |
|---|---|---|---|
| Claude's thinking counts toward `max_tokens` | Add 1200 tokens to the Claude request | Lower Claude's effort | Same fix as the other providers, and unused room costs nothing |
| Claude use must stay under $5 in January 2027 | A monthly spend limit in the Claude Console | Count cost inside Apex | The limit is exact and needs no code |

### Flow
```mermaid
flowchart LR
  A[Apex request, answer size + 1200] --> C{Under the Console limit?}
  C -->|yes| R[Reply]
  C -->|no| E[Error until the limit resets or is raised]
```

### Tests
171 passed and 1 skipped (live AI, no key) on the iOS simulator, before the plan changes above were merged.

### Not checked
A real Claude reply with this change, and whether the Console limit has been set.

---

## Coach follows your day and logs food

### What
The coach now sees the time, today's and tomorrow's sessions, today's plan and the meals logged. It logs food you tell it about, with Undo. A night with no sleep recorded has no score.

### Why it was wrong
It was not given the training plan or the time, it had no way to save a meal, its instructions said to enforce rest, and HRV alone scored a missing night as 42/100.

### Approach
| Problem | Chosen | Alternative | Why |
|---|---|---|---|
| Logging food from chat | A hidden `[meal ...]` line in the reply, like schedule changes | Tool calls, or a second AI call | Works with all four providers and costs nothing extra. Tool calls are more reliable but differ per provider |
| Saving it | Straight away with Undo | Ask first | Chosen by Lakshya |
| Model | Stay on Haiku, compare after | Sonnet | Fix the data first, and Haiku is much cheaper |

### Flow
```mermaid
flowchart LR
  D[Time, sessions, plan, meals] --> C[Coach]
  C -->|meal line| M[Meal saved, XP] --> U[Undo button]
```

### Tests
187 run on the iOS simulator, 0 failures, 1 skipped (live AI, no key).

### Not checked
A real Haiku reply, and the Undo button on screen. Not on the iPhone yet.

---

## Upcoming / Ideas

- **Drill ratings** - rate each drill in the tennis log so trends can show weakest drills
- **Home screen widget** - XP, streak, focus project visible without opening app
