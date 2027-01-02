import Foundation

/// One line of today's plan as the model wrote it.
struct PlanBlock: Identifiable {
    let id = UUID()
    let time: String
    let category: String
    let activity: String

    var key: String { PlanProgress.key(time: time, activity: activity) }

    var iconName: String {
        switch category {
        case "morning":   return "sunrise.fill"
        case "workout":   return "dumbbell.fill"
        case "nutrition": return "fork.knife"
        case "focus":     return "brain.head.profile"
        case "evening":   return "moon.stars.fill"
        default:          return "circle.fill"
        }
    }
}

/// Reads a generated plan: "HH:MM | category | activity" lines (Ollama) or a JSON array (cloud models).
enum PlanParser {
    static let categories = ["morning", "workout", "nutrition", "focus", "evening"]

    static func blocks(from text: String) -> [PlanBlock] {
        let stripped = text
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let pipeBlocks = pipeFormat(stripped)
        if !pipeBlocks.isEmpty { return pipeBlocks }

        for candidate in jsonCandidates(from: stripped) {
            if let data = candidate.data(using: .utf8),
               let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                let blocks = makeBlocks(from: array)
                if !blocks.isEmpty { return blocks }
            }
        }
        return []
    }

    /// Plan data rather than sentences, so it must never be shown as it is.
    static func isRawData(_ text: String) -> Bool {
        let start = text.replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return start.hasPrefix("[") || start.hasPrefix("{")
    }

    /// Only lines that start with a real time count, so JSON with "morning|workout" in it is not misread as pipe lines.
    static func pipeFormat(_ text: String) -> [PlanBlock] {
        text.components(separatedBy: "\n").compactMap { line in
            let parts = line.trimmingCharacters(in: CharacterSet(charactersIn: "-*• \t"))
                .components(separatedBy: "|")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 3, !parts[2].isEmpty else { return nil }
            let time = cleanTime(parts[0])
            guard PlanTiming.minutes(time) != nil else { return nil }
            return PlanBlock(time: time, category: cleanCategory(parts[1]), activity: parts[2])
        }
    }

    private static func jsonCandidates(from text: String) -> [String] {
        var candidates = [text]
        if let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"), start < end {
            candidates.append(String(text[start...end]))
        }
        // A reply cut off part way: keep the items that arrived whole.
        if let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "}"), start < end {
            candidates.append(String(text[start...end]) + "]")
        }
        if text.hasPrefix("{"),
           let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for value in obj.values {
                if let arr = value as? [[String: Any]],
                   let rewrapped = try? JSONSerialization.data(withJSONObject: arr),
                   let str = String(data: rewrapped, encoding: .utf8) {
                    candidates.append(str)
                }
            }
        }
        return candidates
    }

    private static func makeBlocks(from array: [[String: Any]]) -> [PlanBlock] {
        array.compactMap { dict in
            guard let rawTime = dict["time"] as? String,
                  let activity = dict["activity"] as? String,
                  activity.isNotEmpty else { return nil }
            return PlanBlock(time: cleanTime(rawTime), category: cleanCategory(dict["category"] as? String ?? ""), activity: activity)
        }
    }

    /// "08:00-09:00" → "08:00", "7:30" → "07:30", "8:00 PM" → "20:00". Anything else is returned as its first word.
    /// shortcut: a range like "8:00-9:00 PM" keeps the start as morning; handle it if models start writing ranges that way.
    static func cleanTime(_ raw: String) -> String {
        var start = raw.trimmingCharacters(in: .whitespaces)
        if let dash = start.firstIndex(where: { "-–—".contains($0) }) { start = String(start[..<dash]) }
        let compact = start.lowercased().filter { $0 != " " && $0 != "." }
        if let minutes = PlanUpdateEngine.clockMinutes(compact) {
            return String(format: "%02d:%02d", minutes / 60, minutes % 60)
        }
        let first = start.trimmingCharacters(in: .whitespaces).prefix { $0 != " " }
        let parts = first.split(separator: ":")
        if parts.count == 2, let hour = Int(parts[0]), hour < 10 { return "0\(hour):\(parts[1])" }
        return String(first)
    }

    /// "morning|workout" or "Workout/nutrition" → the first known category, else "morning".
    static func cleanCategory(_ raw: String) -> String {
        raw.lowercased()
            .components(separatedBy: CharacterSet(charactersIn: "|/,; "))
            .first(where: { categories.contains($0) }) ?? "morning"
    }
}
