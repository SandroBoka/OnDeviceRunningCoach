import Foundation

struct CoachError: LocalizedError, Sendable {

    let message: String

    static let unloaded = CoachError("Load a local model before sending a message.")
    static let memory = CoachError("Not enough memory. Close other apps and try a smaller context window.")
    static let decode = CoachError("Could not process this turn. Try a smaller context or reload the model.")
    static let tokenizer = CoachError("Could not tokenize this input. Try a shorter message.")

    var errorDescription: String? { message }

    init(_ message: String) { self.message = message }

}
