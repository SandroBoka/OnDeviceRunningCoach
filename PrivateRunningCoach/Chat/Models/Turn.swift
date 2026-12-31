import Foundation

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
    var dataUsed: String?

    var complete: Bool {
        finish == .end && !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

}
