# Apex - Architecture

SwiftUI and SwiftData, iOS 17+, no backend. The Xcode project is generated from `project.yml` with XcodeGen.

```mermaid
flowchart TD
  V[Views: Today, Workouts, Nutrition, Progress, Coach] --> U[Utils: plan, review and trend logic]
  V --> S[Services: Health, AI providers, calendar, GitHub, XP]
  V --> M[(SwiftData models)]
  Q[Setup: goals and sleep times] -->|SleepSchedule| C2[Today plan]
  Q -->|goals saved as Coach Memory| M
  C2 --> A
  G[private/GitHub.json, not in Git] -->|copied at build| S
  F[private/TrainingPlan.json, not in Git] -->|copied at build| T[TrainingPlan]
  T --> C[Plan changes: moves, skips, tournament]
  T -->|days changed| WS[Weekly schedule]
  T -->|today's session and time| A
  M --> P[Lift charts and bests]
  P --> A
  H2[Health weight and typed weigh-ins] --> E2[Weight check]
  E2 -->|offers a lower calorie target| M
  M --> X2[Backup file]
  C --> V
  H[Apple Watch workouts] -->|matched by day| M
  M --> K[Workout streak]
  C --> K
  T --> V
  M --> R[Progression rules]
  T --> R
  R -->|limits and stand-in| W[Weight coach]
  A[AI provider, Claude when it has a key] --> W
  X[Goals, notes, sleep, tennis, effort] --> A
  TD[Time, sessions, plan, meals] --> CH[Coach chat] -->|meal line, undo| M
  W --> V
  V --> D[(Workout draft in UserDefaults)]
  D -->|Finish| M
```

## Built
- Daily loop: morning and evening check-ins, daily plan with check-offs, focus timer.
- Workouts: weekly schedule, gym and tennis logging, Apple Watch import, muscle map, tennis trends.
- Nutrition: meals from a photo or text, calorie and protein targets.
- Sign in with GitHub (browser, read-only); today's commits go to the coach.
- Coach chat that sees today's sessions, plan and meals and logs food you mention (with Undo), with memory, weekly review that adjusts next week, bring your own AI key, demo mode.
- Goals and usual sleep times asked before the first plan; the plan stays between them. Typed sleep when Health has none.
- Training plan: dated sessions, set by set logging, session history, planned meals.
- Next weights picked by AI from a short list the plan's rules allow, with a reason on each. The rules decide when there is no usable answer.
- Effort (Easy, Right, Hard) after each weighted lift, last time's sets, interval and rest timers, editing past gym sessions.
- Lift charts and personal bests, shared with the coach and the daily plan.
- One-tap planned meals, weigh-ins with a weight chart, the calorie check, and a backup export.
- Moving and skipping sessions, tournament week, Apple Watch workouts matched to logged sessions, a streak that keeps rest days.

## Planned
- Compare Haiku and Sonnet on real coach replies.
- Restoring from a backup file.

## What changed
- Workout tracking sprint 1: added `TrainingPlan`, `WorkoutDraft` and `SetLog`; `GymExercise.setsJSON` and `WorkoutSession.planKey` (both optional); gym and tennis saves are now written at once. `DEVLOG.md` is now `BUILD_LOG.md`.
- Workout tracking sprint 2: added `Progression`, `IntervalClock` and the timer and edit screens; `SetLog` keeps planned sets and reps, and plan exercises can set rest, interval lengths and a weekly ramp (all optional).
- Workout tracking sprint 3: added `PlanChanges` (saved apart from the plan, so a change can be undone), `WatchMatching`, `WorkoutStreak` and `PlanChangesView`. The streak is now worked out from saved workouts instead of counted up on each log.
- Workout tracking sprint 4: added `LiftProgress`, `WeightCheck` and `DataExport`; weigh-ins are kept in UserDefaults; on assisted lifts progress now means less help.
- Food targets: without your own numbers, a recent weigh-in and a Lose fat goal now count; permission prompts wait for setup.
- AI weights: added `WeightCoach` (what the AI sees, its limits, reading the answer) and `WeightPicker` (when it runs); `SetLog` keeps the effort (optional). `Progression` is now the limit and the stand-in instead of the decider. Claude Opus 5.6 picks weights when a Claude key is saved and sharing is on, whichever provider the coach uses.
- GitHub sign-in: added `GitHubAuth`; `GitHubService` reads the signed-in account's commits instead of public events for a typed username.
- Sleep and goals: added `SleepSchedule`, `SleepSetup` (saved in UserDefaults) and `SleepGoalsSetupView`; goals are Coach Memory goals.
- Today's plan: the planner now gets the daily targets and today's training plan; `PlanParser` keeps the whole items of a cut-off reply and unreadable data is never shown.
- Plan changes: `TrainingSetup` updates the weekly schedule whenever the plan's days change, and `TrainingPlan.dayLine` gives the daily plan the gym time.
- Claude replies: the Anthropic request adds `reasoningHeadroom` to `max_tokens`, like the other providers. Spending is capped in the Claude Console, not in the app.
- Coach chat: gets the time, sessions, plan and meals; `CoachMemoryEngine` reads `[meal ...]` lines and `CoachView` saves them with an Undo; `sleepScore` is 0 when no sleep was recorded.
