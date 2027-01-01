import SwiftUI
import AudioToolbox

/// Counts the hard and easy efforts, with a beep at each change. The screen stays on while it runs.
struct IntervalTimerView: View {
    @Environment(\.dismiss) private var dismiss

    let clock: IntervalClock
    /// The number of hard efforts finished, when the timer is closed.
    var onFinish: (Int) -> Void

    @State private var startedAt = Date()

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 0.25)) { timeline in
            let state = clock.state(after: timeline.date.timeIntervalSince(startedAt))
            VStack(spacing: 20) {
                Spacer()
                Text(title(state.phase))
                    .apexDisplay(56)
                    .foregroundStyle(state.phase == .hard ? ApexColor.danger : ApexColor.success)
                if state.phase != .finished {
                    Text("\(state.secondsLeft)")
                        .apexDisplay(120)
                        .monospacedDigit()
                        .foregroundStyle(ApexColor.textPrimary)
                }
                Text("Round \(state.round) of \(clock.rounds)")
                    .font(.title3.bold())
                    .foregroundStyle(ApexColor.textSecondary)
                Spacer()
                Button {
                    onFinish(state.completed)
                    dismiss()
                } label: {
                    Text(state.phase == .finished ? "Done" : "Stop")
                        .font(.headline)
                        .foregroundStyle(ApexColor.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(ApexColor.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableStyle())
            }
            .padding()
            .frame(maxWidth: .infinity)
            .onChange(of: state.phase) { AudioServicesPlayAlertSound(1057) }
        }
        .background(ApexColor.background)
        .sensoryFeedback(.impact, trigger: startedAt)
        .onAppear {
            startedAt = Date()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func title(_ phase: IntervalClock.Phase) -> String {
        switch phase {
        case .hard:     return "Hard"
        case .easy:     return "Easy"
        case .finished: return "Done"
        }
    }
}
