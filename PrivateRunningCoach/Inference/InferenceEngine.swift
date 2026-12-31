import Foundation

struct LoadedModel: Sendable {

    let name: String
    let context: Int
    let backend: String
    let loadTime: TimeInterval

}

struct TokenUsage: Sendable {

    let input: Int
    let omitted: Int

}

struct ResponseMetrics: Sendable {

    var usage: TokenUsage?
    var generated = 0
    var firstText: TimeInterval?
    var total: TimeInterval?
    var tokensPerSecond: Double?
    var finish: FinishReason?

}

enum GenerationEvent: Sendable {
    case prompt(TokenUsage)
    case text(String)
    case finished(ResponseMetrics)
}

protocol InferenceEngine: Sendable {
    func load(_ file: ModelFile, window: Int) async throws -> LoadedModel
    func resize(window: Int) async throws -> LoadedModel
    func unload() async
    func count(_ text: String) async throws -> Int
    func generate(_ request: ChatRequest, emit: @Sendable (GenerationEvent) -> Void) async throws
}

struct CoachError: LocalizedError, Sendable {

    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }

    static let unloaded = CoachError("Load a local model before sending a message.")
    static let memory = CoachError("Not enough memory. Close other apps and try a smaller context window.")
    static let decode = CoachError("Could not process this turn. Try a smaller context or reload the model.")
    static let tokenizer = CoachError("Could not tokenize this input. Try a shorter message.")

}
