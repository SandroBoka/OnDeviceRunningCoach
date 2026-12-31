#if DEBUG
import Foundation

/// Only fixed synthetic inputs can reach this report. No store, transcript or session dependencies.
struct CoachChecks: Sendable {

    enum Kind: String, Encodable, Sendable { case smoke, routing }

    struct Report: Encodable, Sendable {

        let kind: Kind
        let results: [Row]

        var score: String {
            "\(results.filter(\.exact).count) of \(results.count) exact routes"
        }

    }

    struct Row: Encodable, Sendable {

        let id: String
        let question: String
        let previous: String?
        let expected: [CoachRoute]
        let trace: CoachTrace
        let exact: Bool
        let syntheticFacts: String?
        let answer: String?

    }

    private static let smoke = [
        CoachCase(
            id: "first", question: "Analyze my last run.", previous: nil,
            expected: [CoachRoute(.lastRun, "latest")]),
        CoachCase(
            id: "follow", question: "How did it compare?", previous: "Analyze my last run.",
            expected: [CoachRoute(.compareRun, "history")]),
        CoachCase(
            id: "sleep", question: "In my records, does more sleep make me run faster?", previous: nil,
            expected: [CoachRoute(.sleepVsRun, "history", [.sleep, .pace])]),
    ]

    let engine: any InferenceEngine

    func run(_ kind: Kind, settings: GenerationSettings, progress: @Sendable (String) -> Void) async throws
        -> Report
    {
        let cases = try kind == .routing ? CoachCase.bank() : Self.smoke
        let router = CoachRouter(engine: engine)
        var previous: CoachContext?
        var rows: [Row] = []
        for (index, item) in cases.enumerated() {
            try Task.checkCancellation()
            let step = "\(index + 1) of \(cases.count)"
            let trace: CoachTrace
            var facts: String?
            var answer: String?
            switch kind {
            case .routing:
                progress("Routing · " + step)
                let start = ProcessInfo.processInfo.systemUptime
                let decision = try await router.route(item.question, previous: item.prior, settings: settings)
                trace = CoachTrace(decision, start: start)
            case .smoke:
                let example = SyntheticAnalysis.example
                let pipeline = CoachPipeline(
                    engine: engine, reader: example, now: { example.snapshot.lastDay })
                let reply = try await pipeline.run(
                    item.question, previous: item.previous == nil ? nil : previous,
                    settings: settings
                ) { stage in progress(stage.rawValue + " · " + step) }
                trace = reply.trace
                previous = reply.context
                facts = reply.dataUsed
                answer = reply.answer
            }
            rows.append(
                Row(
                    id: item.id, question: item.question, previous: item.previous, expected: item.expected,
                    trace: trace, exact: item.matches(trace.actual), syntheticFacts: facts, answer: answer))
        }
        try Task.checkCancellation()
        return Report(kind: kind, results: rows)
    }

}
#endif
