import Foundation

enum CoachResources {
    static func data(_ name: String, _ ext: String) throws -> Data {

        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else {
            throw CoachError.decode
        }

        return try Data(contentsOf: url)
    }

    static func encoded<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func classifier(
        _ question: String, previous: String?, settings: GenerationSettings
    ) throws -> ChatRequest {
        let prefix = String(decoding: try data("router-prefix", "txt"), as: UTF8.self)
        let grammar = String(decoding: try data("routes", "gbnf"), as: UTF8.self)
        var input = ["question": question]
        input["previous_question"] = previous
        var greedy = settings
        greedy.temperature = 0
        greedy.maximum = 192
        return try ChatRequest(
            mode: .normal, question: prefix + "\nInput: " + encoded(input) + "\nOutput:",
            settings: greedy, routeGrammar: grammar)
    }
}

extension InferenceEngine {

    /// The same cancellable native call serves all three paths. Private drafts never stream to UI.
    func buffered(_ request: ChatRequest) async throws -> CoachGeneration {
        try Task.checkCancellation()
        let (events, sink) = AsyncStream<GenerationEvent>.makeStream()
        defer { sink.finish() }
        try await generate(request) { sink.yield($0) }
        sink.finish()
        try Task.checkCancellation()
        var text = ""
        var metrics = ResponseMetrics()
        var input: Int?
        for await event in events {
            switch event {
            case .prompt(let usage): input = usage.input
            case .text(let piece): text += piece
            case .finished(let result): metrics = result
            }
        }
        try Task.checkCancellation()

        if metrics.finish == .cancelled { throw CancellationError() }

        return CoachGeneration(
            text: text, finish: metrics.finish,
            usage: CoachUsage(input: input ?? metrics.usage?.input, output: metrics.generated))
    }

}
