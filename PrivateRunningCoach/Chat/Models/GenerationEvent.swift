import Foundation

enum GenerationEvent: Sendable {
    case prompt(TokenUsage)
    case text(String)
    case finished(ResponseMetrics)
}
