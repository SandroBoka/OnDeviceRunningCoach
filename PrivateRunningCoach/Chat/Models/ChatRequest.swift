import Foundation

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
