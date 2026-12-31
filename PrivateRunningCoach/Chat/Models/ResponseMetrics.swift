import Foundation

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
