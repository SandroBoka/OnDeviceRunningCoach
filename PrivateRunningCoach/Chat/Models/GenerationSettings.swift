import Foundation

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
