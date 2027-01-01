# Apex - Architecture

SwiftUI and SwiftData, iOS 17+, no backend. The Xcode project is generated from `project.yml` with XcodeGen.

```mermaid
flowchart TD
  V[Views: Today, Workouts, Nutrition, Progress, Coach] --> U[Utils: plan, review and trend logic]
  V --> S[Services: Health, AI providers, calendar, GitHub, XP]
  V --> M[(SwiftData models)]
  F[private/TrainingPlan.json, not in Git] -->|copied at build| T[TrainingPlan]
  T --> C[Plan changes: moves, skips, tournament]
  C --> V
  H[Apple Watch workouts] -->|matched by day| M
  M --> K[Workout streak]
  C --> K
  T --> V
  M --> R[Progression rules]
  T --> R
  R --> V
  V --> D[(Workout draft in UserDefaults)]
  D -->|Finish| M
```

## Built
- Daily loop: morning and evening check-ins, daily plan with check-offs, focus timer.
- Workouts: weekly schedule, gym and tennis logging, Apple Watch import, muscle map, tennis trends.
- Nutrition: meals from a photo or text, calorie and protein targets.
- Coach chat with memory, weekly review that adjusts next week, bring your own AI key, demo mode.
- Training plan: dated sessions, set by set logging, session history, planned meals.
- Next weights from the plan's rules, last time's sets, interval and rest timers, editing past gym sessions.
- Moving and skipping sessions, tournament week, Apple Watch workouts matched to logged sessions, a streak that keeps rest days.

## Planned
- Progress charts and personal bests, coach access to lifts, data export.

## What changed
- Workout tracking sprint 1: added `TrainingPlan`, `WorkoutDraft` and `SetLog`; `GymExercise.setsJSON` and `WorkoutSession.planKey` (both optional); gym and tennis saves are now written at once. `DEVLOG.md` is now `BUILD_LOG.md`.
- Workout tracking sprint 2: added `Progression`, `IntervalClock` and the timer and edit screens; `SetLog` keeps planned sets and reps, and plan exercises can set rest, interval lengths and a weekly ramp (all optional).
- Workout tracking sprint 3: added `PlanChanges` (saved apart from the plan, so a change can be undone), `WatchMatching`, `WorkoutStreak` and `PlanChangesView`. The streak is now worked out from saved workouts instead of counted up on each log.
