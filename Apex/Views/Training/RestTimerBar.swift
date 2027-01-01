import SwiftUI
import UserNotifications

/// The countdown between sets.
struct RestTimerBar: View {
    var endsAt: Date
    var adjust: (TimeInterval) -> Void
    var skip: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Text("Rest").apexLabel()
            Text(timerInterval: Date()...max(endsAt, Date()), countsDown: true)
                .font(.title2.bold())
                .monospacedDigit()
                .foregroundStyle(ApexColor.textPrimary)
            Spacer()
            Button("−15") { adjust(-15) }
            Button("+15") { adjust(15) }
            Button("Skip", action: skip)
        }
        .font(.subheadline.bold())
        .tint(ApexColor.accent)
        .padding()
        .background(ApexColor.cardBg)
    }
}

/// Tells you the rest is over if the phone is locked or you are in another app.
enum RestAlert {
    private static let identifier = "apex_rest_timer"

    static func schedule(at date: Date) {
        cancel()
        let wait = date.timeIntervalSinceNow
        guard wait > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = "Time for your next set."
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: identifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }
}
