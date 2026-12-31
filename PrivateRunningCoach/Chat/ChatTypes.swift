import Foundation

enum ChatMode: String, CaseIterable, Sendable {
    case normal = "Normal Chat"
    case benchmark = "Benchmark"
}

struct GenerationSettings: Sendable, Equatable {

    static let windows = [1024, 2048, 4096]
    static let outputLimits = [128, 256, 512, 1024]
    static let defaultPrompt =
        "You are a helpful offline assistant. Respond in English. Use the context provided when relevant. If information is missing, say so. Do not invent personal facts."

    var window = 2048
    var maximum = 512
    var temperature = 0.0

    init() {}

    init(defaults: UserDefaults) {
        let window = defaults.integer(forKey: "window")
        let maximum = defaults.integer(forKey: "maximum")
        let temperature = defaults.double(forKey: "temperature")
        if Self.windows.contains(window) { self.window = window }
        if Self.outputLimits.contains(maximum) { self.maximum = maximum }
        if (0...1).contains(temperature) { self.temperature = temperature }
    }

    func save(to defaults: UserDefaults) {
        defaults.set(window, forKey: "window")
        defaults.set(maximum, forKey: "maximum")
        defaults.set(temperature, forKey: "temperature")
    }

}

enum FinishReason: String, Sendable {
    case end = "End of generation"
    case limit = "Token limit"
    case cancelled = "Stopped"
    case failed = "Error"
}

struct Turn: Identifiable, Sendable {

    let id = UUID()
    let question: String
    var answer = ""
    var finish: FinishReason?

    var complete: Bool {
        finish == .end && !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

}

struct ChatRequest: Sendable {

    let mode: ChatMode
    let question: String
    let settings: GenerationSettings
    let system: String
    let facts: String
    let history: [Turn]

    init(
        mode: ChatMode, question: String, settings: GenerationSettings,
        system: String = "", facts: String = "", history: [Turn] = []
    ) {
        self.mode = mode
        self.question = question
        self.settings = settings
        self.system = mode == .normal ? system : ""
        self.facts = mode == .normal ? facts : ""
        self.history = mode == .normal ? history.filter(\.complete) : []
    }

}

/// Future computed running facts can use the same unprivileged channel as manual notes.
protocol SessionFactsProvider {
    func facts() -> String
}
