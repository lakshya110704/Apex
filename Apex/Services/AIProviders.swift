import Foundation

// MARK: - Errors

enum ClaudeError: LocalizedError {
    case noAPIKey(String)
    case consentRequired(String)
    case imagesNotSupported(String)
    case imageConversionFailed
    case parseError
    case networkError
    case apiError(Int, String)

    var errorDescription: String? {
        switch self {
        case .noAPIKey(let name):
            return "No API key for \(name). Add one in Settings, or turn on Demo mode there to try Apex without a key."
        case .consentRequired(let company):
            return "Turn on data sharing for \(company) in Settings first. Your health summary and meal photos are sent to \(company) when you use AI features."
        case .imagesNotSupported(let name):
            return "\(name) can't read photos here. Choose Gemini, OpenAI or Claude in Settings, or use Type it out."
        case .imageConversionFailed:
            return "Failed to process image."
        case .parseError:
            return "Could not parse the response."
        case .networkError:
            return "No connection to the AI service. Check your internet and try again."
        case .apiError(429, _):
            return "AI quota reached. Wait a bit and try again."
        case .apiError(let code, let body):
            var text = "API error \(code)"
            if let detail = AIProvider.errorDetail(fromBody: body) { text += ": \(detail)" }
            if code == 404 {
                text += " The model may have been retired. In Settings, tap Find available models."
            } else {
                text += " Check your key and model in Settings."
            }
            return text
        }
    }
}

// MARK: - Request model

struct AIMessage {
    enum Role: String { case user, assistant }
    let role: Role
    let text: String
}

struct AIReply: Equatable {
    var text: String
    /// The provider stopped at the output token limit, so the text may end mid-sentence.
    var truncated: Bool

    /// The text up to its last finished sentence (or closed save line), for a reply that was cut off.
    /// Unchanged when that would throw away most of it.
    static func trimmedToLastSentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.lastIndex(where: { ".!?]".contains($0) }) else { return trimmed }
        let kept = String(trimmed[...last])
        return kept.count >= trimmed.count / 3 ? kept : trimmed
    }
}

struct AIRequestSpec {
    var system: String
    var messages: [AIMessage]
    var maxTokens: Int
    var wantsJSON = false
    /// A JPEG attached to the last user message.
    var imageJPEG: Data?
}

// MARK: - Providers

enum AIProvider: String, CaseIterable, Identifiable {
    case gemini, openai, anthropic, local

    var id: String { rawValue }

    /// Reasoning models spend tokens thinking before the visible reply; without headroom the reply can come back empty.
    static let reasoningHeadroom = 1200

    var displayName: String {
        switch self {
        case .gemini:    return "Google Gemini"
        case .openai:    return "OpenAI"
        case .anthropic: return "Anthropic Claude"
        case .local:     return "Local (Ollama)"
        }
    }

    /// Who receives your data when this provider is selected.
    var company: String {
        switch self {
        case .gemini:    return "Google"
        case .openai:    return "OpenAI"
        case .anthropic: return "Anthropic"
        case .local:     return "your own server"
        }
    }

    var isCloud: Bool { self != .local }
    var supportsImages: Bool { self != .local }

    var defaultModel: String {
        switch self {
        case .gemini:    return "gemini-3.6-flash"
        case .openai:    return "gpt-4o-mini"
        case .anthropic: return "claude-haiku-5-5"
        case .local:     return "llama3.2"
        }
    }

    /// A better model for choosing weights than the one picked in Settings. Nil uses the Settings model.
    var weightsModel: String? {
        switch self {
        case .gemini:         return "gemini-3.8-flash"
        case .anthropic:      return "claude-opus-5-6"
        case .openai, .local: return nil
        }
    }

    /// Who picks the weights: Claude when it has a key and sharing is on, whichever provider the coach uses.
    static func forWeights(selected: AIProvider, claudeReady: Bool) -> AIProvider {
        claudeReady ? .anthropic : selected
    }

    var keyPlaceholder: String {
        switch self {
        case .gemini:    return "AIza..."
        case .openai:    return "sk-..."
        case .anthropic: return "sk-ant-..."
        case .local:     return ""
        }
    }

    var keyURL: URL? {
        switch self {
        case .gemini:    return URL(string: "https://aistudio.google.com/apikey")
        case .openai:    return URL(string: "https://platform.openai.com/api-keys")
        case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")
        case .local:     return nil
        }
    }

    /// Keychain account. Gemini keeps the original name so keys saved by earlier builds still work.
    var keychainAccount: String {
        self == .gemini ? "apex_claude_api_key" : "apex_key_\(rawValue)"
    }

    /// UserDefaults key. Gemini keeps the original name so earlier consent still counts.
    var consentDefaultsKey: String {
        self == .gemini ? "apex_ai_consent" : "apex_ai_consent_\(rawValue)"
    }

    /// Local keeps its original key so a model name saved by earlier builds still counts.
    var modelDefaultsKey: String { self == .local ? "apex_local_ai_model" : "apex_ai_model_\(rawValue)" }

    // MARK: Build the request

    func urlRequest(_ spec: AIRequestSpec, apiKey: String, model: String, localBaseURL: String = "") throws -> URLRequest {
        if spec.imageJPEG != nil && !supportsImages { throw ClaudeError.imagesNotSupported(displayName) }

        var request: URLRequest
        let body: [String: Any]

        switch self {
        case .gemini:
            guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
                throw ClaudeError.networkError
            }
            request = URLRequest(url: url)
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            body = [
                "contents": geminiContents(spec),
                "systemInstruction": ["parts": [["text": spec.system]]],
                "generationConfig": ["maxOutputTokens": spec.maxTokens + Self.reasoningHeadroom],
            ]

        case .openai:
            guard let url = URL(string: "https://api.openai.com/v1/chat/completions") else { throw ClaudeError.networkError }
            request = URLRequest(url: url)
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            var b: [String: Any] = [
                "model": model,
                "messages": [["role": "system", "content": spec.system]] + openAIMessages(spec),
                "max_completion_tokens": spec.maxTokens + Self.reasoningHeadroom,
            ]
            if spec.wantsJSON { b["response_format"] = ["type": "json_object"] }
            body = b

        case .anthropic:
            guard let url = URL(string: "https://api.anthropic.com/v1/messages") else { throw ClaudeError.networkError }
            request = URLRequest(url: url)
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = [
                "model": model,
                "max_tokens": spec.maxTokens + Self.reasoningHeadroom,
                "system": spec.system,
                "messages": anthropicMessages(spec),
            ]

        case .local:
            guard let url = URL(string: "\(localBaseURL)/api/chat") else { throw ClaudeError.networkError }
            request = URLRequest(url: url, timeoutInterval: 90)
            var b: [String: Any] = [
                "model": model,
                "messages": [["role": "system", "content": spec.system]]
                    + spec.messages.map { ["role": $0.role.rawValue, "content": $0.text] },
                "stream": false,
                "options": ["num_predict": spec.maxTokens + Self.reasoningHeadroom],
            ]
            if spec.wantsJSON { b["format"] = "json" }
            body = b
        }

        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    // MARK: Parse the reply

    func parseReply(_ data: Data) throws -> String {
        try parseFullReply(data).text
    }

    /// The reply text, and whether the provider stopped because it hit the output token limit.
    func parseFullReply(_ data: Data) throws -> AIReply {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ClaudeError.parseError }
        let text: String?
        let stopReason: String?
        switch self {
        case .gemini:
            let candidate = (json["candidates"] as? [[String: Any]])?.first
            let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]]
            // Gemini's thinking models mark their thought parts; never show those.
            text = parts?.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
            stopReason = candidate?["finishReason"] as? String
        case .openai:
            let choice = (json["choices"] as? [[String: Any]])?.first
            text = (choice?["message"] as? [String: Any])?["content"] as? String
            stopReason = choice?["finish_reason"] as? String
        case .anthropic:
            let blocks = json["content"] as? [[String: Any]]
            text = blocks?.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            stopReason = json["stop_reason"] as? String
        case .local:
            text = (json["message"] as? [String: Any])?["content"] as? String
            stopReason = json["done_reason"] as? String
        }
        let truncated = ["MAX_TOKENS", "length", "max_tokens"].contains(stopReason ?? "")
        guard let reply = text, !reply.isEmpty else {
            // A reasoning model can spend the whole budget thinking; report that as a cut-off reply so it is retried.
            if truncated { return AIReply(text: "", truncated: true) }
            throw ClaudeError.parseError
        }
        return AIReply(text: reply, truncated: truncated)
    }

    // MARK: Per-provider message shapes

    private func geminiContents(_ spec: AIRequestSpec) -> [[String: Any]] {
        spec.messages.enumerated().map { index, message in
            var parts: [[String: Any]] = [["text": message.text]]
            if let image = spec.imageJPEG, index == lastUserIndex(spec) {
                parts.append(["inline_data": ["mime_type": "image/jpeg", "data": image.base64EncodedString()]])
            }
            return ["role": message.role == .user ? "user" : "model", "parts": parts]
        }
    }

    private func openAIMessages(_ spec: AIRequestSpec) -> [[String: Any]] {
        spec.messages.enumerated().map { index, message in
            if let image = spec.imageJPEG, index == lastUserIndex(spec) {
                let content: [[String: Any]] = [
                    ["type": "text", "text": message.text],
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(image.base64EncodedString())"]],
                ]
                return ["role": message.role.rawValue, "content": content]
            }
            return ["role": message.role.rawValue, "content": message.text]
        }
    }

    private func anthropicMessages(_ spec: AIRequestSpec) -> [[String: Any]] {
        spec.messages.enumerated().map { index, message in
            if let image = spec.imageJPEG, index == lastUserIndex(spec) {
                let content: [[String: Any]] = [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image.base64EncodedString()]],
                    ["type": "text", "text": message.text],
                ]
                return ["role": message.role.rawValue, "content": content]
            }
            return ["role": message.role.rawValue, "content": message.text]
        }
    }

    private func lastUserIndex(_ spec: AIRequestSpec) -> Int? {
        spec.messages.lastIndex { $0.role == .user }
    }
}

// MARK: - Errors and model lists from the provider

extension AIProvider {
    /// The human message inside a provider's JSON error body, if there is one.
    static func errorDetail(fromBody body: String) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else { return nil }
        let message = (json["error"] as? [String: Any])?["message"] as? String ?? json["message"] as? String
        guard let text = message?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text.count > 220 ? String(text.prefix(220)) + "..." : text
    }

    func modelsRequest(apiKey: String) -> URLRequest? {
        let urlString: String
        switch self {
        case .gemini:    urlString = "https://generativelanguage.googleapis.com/v1beta/models?pageSize=200"
        case .openai:    urlString = "https://api.openai.com/v1/models"
        case .anthropic: urlString = "https://api.anthropic.com/v1/models?limit=100"
        case .local:     return nil
        }
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        switch self {
        case .gemini:
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        case .openai:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        case .anthropic:
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .local:
            break
        }
        return request
    }

    /// Ollama treats "llama3.2" and "llama3.2:latest" as the same model.
    static func installedName(_ name: String, in installed: [String]) -> String? {
        func base(_ n: String) -> String { n.hasSuffix(":latest") ? String(n.dropLast(7)) : n }
        let wanted = base(name.trimmingCharacters(in: .whitespaces))
        guard !wanted.isEmpty else { return nil }
        return installed.first { base($0) == wanted }
    }

    static func localModelInstalled(_ name: String, in installed: [String]) -> Bool {
        installedName(name, in: installed) != nil
    }

    /// Model ids this provider says it can chat with, sorted.
    func parseModels(_ data: Data) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let ids: [String]
        switch self {
        case .gemini:
            let models = json["models"] as? [[String: Any]] ?? []
            ids = models
                .filter { ($0["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true }
                .compactMap { ($0["name"] as? String)?.replacingOccurrences(of: "models/", with: "") }
        case .openai:
            let all = (json["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            ids = all.filter { $0.hasPrefix("gpt") || $0.hasPrefix("chatgpt") || $0.range(of: "^o[0-9]", options: .regularExpression) != nil }
        case .anthropic:
            ids = (json["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }.filter { $0.hasPrefix("claude") }
        case .local:
            // Ollama's /api/tags: {"models":[{"name":"llama3.2:latest"}, ...]}
            ids = (json["models"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        }
        // Gemini's own models first, then the rest, each group alphabetical.
        return Array(Set(ids)).sorted { x, y in
            let rx = x.hasPrefix("gemini") ? 0 : 1, ry = y.hasPrefix("gemini") ? 0 : 1
            return rx != ry ? rx < ry : x < y
        }
    }
}

// MARK: - Demo mode

/// Built-in replies for trying Apex without a key (App Review, portfolio viewers). Nothing leaves the phone.
/// Replies are short, use the numbers Apex already has, and always say they are demo replies.
enum DemoAI {
    static let footer = "_Demo reply. Add a key in Settings for real coaching._"

    // MARK: Meals

    /// Rough per-portion numbers: kcal, protein, carbs, fat.
    private static let foods: [(words: [String], kcal: Int, p: Double, c: Double, f: Double)] = [
        (["chicken"], 280, 45, 0, 9), (["rice"], 240, 5, 52, 1), (["egg"], 150, 12, 1, 10),
        (["salad"], 120, 3, 10, 7), (["pasta"], 380, 13, 72, 4), (["pizza"], 570, 24, 66, 22),
        (["burger"], 540, 28, 40, 28), (["oat", "porridge"], 300, 10, 52, 6), (["banana"], 105, 1, 27, 0),
        (["shake", "whey"], 160, 30, 5, 2), (["salmon", "fish"], 350, 34, 0, 22), (["paneer", "tofu"], 300, 20, 6, 22),
        (["dal", "lentil"], 230, 14, 36, 3), (["roti", "bread", "toast"], 160, 5, 30, 2), (["yogurt", "curd"], 150, 12, 12, 5),
        (["sandwich"], 420, 20, 45, 16), (["steak", "beef"], 450, 48, 0, 28), (["fries", "chips"], 360, 4, 46, 17),
    ]

    static func meal(fromText description: String) -> MealAnalysis {
        let text = description.lowercased()
        let hits = foods.filter { food in food.words.contains { text.contains($0) } }
        guard !hits.isEmpty else {
            return MealAnalysis(description: description.isEmpty ? "Meal" : description, estimatedCalories: 450,
                                proteinGrams: 20, carbsGrams: 50, fatGrams: 16, confidence: "low",
                                feedback: "Demo estimate for an average meal. Add a key in Settings for a real estimate.")
        }
        return MealAnalysis(
            description: description,
            estimatedCalories: hits.reduce(0) { $0 + $1.kcal },
            proteinGrams: hits.reduce(0) { $0 + $1.p },
            carbsGrams: hits.reduce(0) { $0 + $1.c },
            fatGrams: hits.reduce(0) { $0 + $1.f },
            confidence: "low",
            feedback: "Demo estimate from a small built-in food list. Add a key in Settings for a real estimate."
        )
    }

    static let photoMeal = MealAnalysis(
        description: "Chicken rice bowl with vegetables (demo)", estimatedCalories: 620,
        proteinGrams: 42, carbsGrams: 68, fatGrams: 16, confidence: "low",
        feedback: "Demo mode can't read photos, so this is a sample result. Add a key in Settings to analyze your real meal."
    )

    // MARK: Plan

    /// A plan in the cloud JSON format, built around today's scheduled sessions.
    static func plan(context: ApexContext) -> String {
        let tired = (1...2).contains(context.energyLevel) || context.recoveryRating.lowercased().contains("low")
        let workout = context.scheduledWorkoutsToday.first ?? context.recentWorkoutTypes.first ?? "Gym"
        let wake = context.sleepSchedule.map { PlanUpdateEngine.clock($0.wake(on: Date())) } ?? "07:00"
        let windDown = context.sleepSchedule.map { PlanUpdateEngine.clock(($0.bedtime(on: Date()) + 24 * 60 - 30) % (24 * 60)) } ?? "22:00"
        let items: [(String, String, String)] = [
            (wake, "morning", "Wake up, water and 10 min walk"),
            ("08:00", "nutrition", "High-protein breakfast"),
            ("09:30", "focus", "Deep work block, phone away"),
            ("13:00", "nutrition", "Lunch with lean protein and veg"),
            ("17:30", "workout", tired ? "Easy \(workout.lowercased()) or mobility, 30 min" : "\(workout) session"),
            ("19:30", "nutrition", "Dinner, aim for your protein target"),
            (windDown, "evening", "Screens off, wind down for sleep"),
        ]
        let rows = items.map { #"{"time":"\#($0.0)","category":"\#($0.1)","activity":"\#($0.2)"}"# }
        return "[" + rows.joined(separator: ",") + "]"
    }

    // MARK: Weekly review

    /// A short review from the numbers in `WeeklyReviewEngine.dataBlock`, with one suggestion to try Accept.
    static func weeklyReview(data: String, nextWeek: Date) -> String {
        func first(_ pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: data, range: NSRange(data.startIndex..., in: data)),
                  let range = Range(match.range(at: 1), in: data) else { return nil }
            return String(data[range])
        }
        var sentences: [String] = []
        if let done = first(#"Scheduled sessions done: (\d+ of \d+)"#) {
            sentences.append("You got through \(done) of your scheduled sessions this week.")
        }
        if let sessions = first(#"Sessions logged: (\d+)"#), let before = first(#"Week before: (\d+)"#) {
            let now = Int(sessions) ?? 0, prev = Int(before) ?? 0
            sentences.append(now >= prev
                ? "That's \(now) sessions, up from \(prev) the week before. Keep that rhythm."
                : "That's \(now) sessions against \(prev) the week before, so protect your training slots next week.")
        }
        if let missed = first(#"Missed: ([^.\n]+)"#) {
            sentences.append("Missed: \(missed). Pick one of those to make up early in the week.")
        }
        if sentences.isEmpty { sentences.append("A quiet week on the log. Start next week with one session you know you'll do.") }
        sentences.append("For next week, add one easy Saturday morning run to build your base.")
        return sentences.joined(separator: " ") + "\n\n" + footer
            + "\n[schedule run: sat 08:00 from \(CoachMemoryEngine.isoDay(nextWeek))]"
            + "\n[focus: Keep the easy days easy and make the Saturday run conversational]"
    }

    // MARK: Chat

    /// Answers the last user message from Apex's own numbers. Handles the evening and morning prompts too.
    static func chat(lastMessage: String, context: ApexContext, today: Date = Date()) -> String {
        let text = lastMessage.lowercased()

        if text.contains("respond only with valid json") && text.contains("\"summary\"") {
            return #"{"summary":"Solid day: you showed up and logged it, which is what builds streaks. (Demo reply)","priority":"Get to bed on time and start tomorrow with your first planned session."}"#
        }
        if text.contains("morning motivation") {
            return "New day, clean slate. Hit your first plan item before 9 and the rest follows. (Demo reply, add a key in Settings for real coaching.)"
        }

        var reply: String
        if text.contains("protein") || text.contains("calorie") || text.contains("eat") || text.contains("food") {
            if context.proteinTarget > 0 {
                let left = context.proteinTarget - Int(context.proteinGrams)
                let kcalLeft = context.calorieTarget - context.todayMealCalories
                reply = left > 0
                    ? "You have **\(left) g protein** and about **\(max(kcalLeft, 0)) kcal** left today. A chicken or paneer dinner covers most of it."
                    : "You've hit your protein target today. Keep dinner light and you'll land near **\(context.calorieTarget) kcal**."
            } else {
                reply = "Log a meal and allow body weight in Health (or set a target in Settings) and I'll track what's left for the day."
            }
        } else if text.contains("recover") || text.contains("push") || text.contains("tired") || text.contains("sleep") {
            if context.sleepHours > 0 {
                let good = context.sleepHours >= 7 && (context.hrv == 0 || context.hrv >= context.weeklyAvgHRV * 0.95)
                reply = good
                    ? "You slept **\(String(format: "%.1f", context.sleepHours)) h**, so you're good to push today. Go hard in your main session."
                    : "Only **\(String(format: "%.1f", context.sleepHours)) h** of sleep. Train, but keep it moderate and get to bed early."
            } else {
                reply = "I don't have sleep data yet. Connect Health or do the morning check-in and I'll tell you how hard to go."
            }
        } else if text.contains("today") || text.contains("plan") || text.contains("workout") || text.contains("train") {
            reply = context.scheduledWorkoutsToday.isEmpty
                ? "Nothing is scheduled today. A 30-minute session or a long walk keeps the week on track."
                : "Today is **\(context.scheduledWorkoutsToday.joined(separator: " and "))**. Eat something light 90 minutes before."
        } else {
            reply = "Good question. In demo mode I can answer about your protein and calories, recovery, and today's training."
        }

        // Show the memory flow: a stated goal is saved like a real coach would.
        if let range = lastMessage.range(of: #"(my goal is|i want to) [^.!?\n]+"#, options: [.regularExpression, .caseInsensitive]) {
            let goal = lastMessage[range]
                .replacingOccurrences(of: #"(?i)^(my goal is( to)?|i want to)\s*"#, with: "", options: .regularExpression)
            if goal.count > 3 {
                reply = "Noted, I'll hold you to that. " + reply
                return reply + "\n\n" + footer + "\n[remember goal: \(goal.prefix(1).uppercased() + goal.dropFirst())]"
            }
        }
        return reply + "\n\n" + footer
    }
}
