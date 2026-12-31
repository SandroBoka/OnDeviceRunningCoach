import Foundation

struct ChatRequest: Sendable {

    let mode: ChatMode
    let question: String
    let settings: GenerationSettings
    let system: String
    let facts: String
    let history: [Turn]
    let routeGrammar: String?
    let compactQuestion: String?

    init(
        mode: ChatMode, question: String, settings: GenerationSettings,
        system: String = "", facts: String = "", history: [Turn] = [],
        routeGrammar: String? = nil, compactQuestion: String? = nil
    ) {
        self.mode = mode
        self.question = question
        self.settings = settings
        self.system = mode == .normal ? system : ""
        self.facts = mode == .normal ? facts : ""
        self.history = mode == .normal ? history.filter(\.complete) : []
        self.routeGrammar = mode == .normal ? routeGrammar : nil
        self.compactQuestion = mode == .normal ? compactQuestion : nil
    }

}
