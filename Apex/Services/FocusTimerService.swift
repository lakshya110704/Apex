import Foundation
import Observation

/// The running focus session. Time is measured from the start time, not by counting ticks, because iOS stops
/// the app's timers while the phone is locked or another app is open. The start is saved, so a session also
/// survives iOS closing the app in the background.
@Observable
final class FocusTimerService {
    /// A session left running by mistake is cut off here.
    static let maxSeconds = 8 * 3600

    private(set) var isRunning = false
    private(set) var currentProjectName = ""
    private(set) var currentProjectCategory = ProjectCategory.personal
    private(set) var startTime: Date?
    private(set) var elapsedSeconds = 0

    private var timer: Timer?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var elapsedFormatted: String {
        let h = elapsedSeconds / 3600
        let m = (elapsedSeconds % 3600) / 60
        let s = elapsedSeconds % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%02d:%02d", m, s)
    }

    static func elapsed(from start: Date, to now: Date) -> Int {
        min(max(0, Int(now.timeIntervalSince(start))), maxSeconds)
    }

    func start(projectName: String, category: ProjectCategory, now: Date = Date()) {
        defaults.set(projectName, forKey: UserDefaultsKeys.focusProject)
        defaults.set(category.rawValue, forKey: UserDefaultsKeys.focusCategory)
        defaults.set(now, forKey: UserDefaultsKeys.focusStart)
        run(projectName: projectName, category: category, since: now, now: now)
    }

    /// Picks up a session that was running when iOS closed the app. Does nothing when one is already running.
    func restore(now: Date = Date()) {
        guard !isRunning, let start = defaults.object(forKey: UserDefaultsKeys.focusStart) as? Date else { return }
        let category = defaults.string(forKey: UserDefaultsKeys.focusCategory).flatMap(ProjectCategory.init(rawValue:))
        run(projectName: defaults.string(forKey: UserDefaultsKeys.focusProject) ?? "",
            category: category ?? .personal, since: start, now: now)
    }

    func refresh(now: Date = Date()) {
        guard let startTime else { return }
        elapsedSeconds = Self.elapsed(from: startTime, to: now)
    }

    @discardableResult
    func stop(now: Date = Date()) -> (name: String, category: ProjectCategory, minutes: Int, start: Date, end: Date) {
        timer?.invalidate()
        timer = nil
        let start = startTime ?? now
        let seconds = Self.elapsed(from: start, to: now)
        [UserDefaultsKeys.focusProject, UserDefaultsKeys.focusCategory, UserDefaultsKeys.focusStart]
            .forEach { defaults.removeObject(forKey: $0) }
        isRunning = false
        startTime = nil
        elapsedSeconds = 0
        return (currentProjectName, currentProjectCategory, max(1, seconds / 60),
                start, start.addingTimeInterval(TimeInterval(seconds)))
    }

    private func run(projectName: String, category: ProjectCategory, since start: Date, now: Date) {
        timer?.invalidate()
        currentProjectName = projectName
        currentProjectCategory = category
        startTime = start
        isRunning = true
        refresh(now: now)
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
