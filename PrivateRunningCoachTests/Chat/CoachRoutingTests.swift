import XCTest

@testable import PrivateRunningCoach

actor CoachTestEngine: InferenceEngine {

    let started = AsyncStream<Void>.makeStream()
    private(set) var requests: [ChatRequest] = []
    private let proposal: String
    private let answer: String
    private let finish: FinishReason
    private let pause: Bool

    init(
        proposal: String = #"{"routes":[{"intent":"last_run","period":"latest","metrics":["distance"]}]}"#,
        answer: String = "The run covered 5.00 km.", finish: FinishReason = .end, pause: Bool = false
    ) {
        self.proposal = proposal
        self.answer = answer
        self.finish = finish
        self.pause = pause
    }

    func load(_ file: ModelFile, window: Int) -> LoadedModel { resize(window: window) }

    func resize(window: Int) -> LoadedModel {
        LoadedModel(name: "Test", context: window, backend: "Test", loadTime: 0)
    }

    func unload() {}

    func count(_ text: String) -> Int { text.count }

    func generate(_ request: ChatRequest, emit: @Sendable (GenerationEvent) -> Void) async throws {
        requests.append(request)
        started.continuation.yield()
        if pause { try? await Task.sleep(for: .seconds(30)) }
        emit(.prompt(TokenUsage(input: 40, omitted: 0)))
        emit(.text(request.routeGrammar == nil ? answer : proposal))
        emit(.finished(ResponseMetrics(generated: 12, finish: finish)))
    }

}

final class CoachRoutingTests: XCTestCase {

    private struct Replay: Decodable {

        struct Item: Decodable {

            let id: String
            let raw_D: String

        }

        let cases: [Item]

    }

    func testMacReplay() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "mac-replay", withExtension: "json"))
        let replay = try JSONDecoder().decode(Replay.self, from: Data(contentsOf: url))
        let proposals = Dictionary(uniqueKeysWithValues: replay.cases.map { ($0.id, $0.raw_D) })
        let bank = try CoachCase.bank()
        XCTAssertEqual(bank.count, 104)
        var exact = 0
        var rejected = 0
        var wrong = 0
        var forbidden = 0
        var noRead = 0
        var model = 0
        for item in bank {
            let engine = CoachTestEngine(proposal: try XCTUnwrap(proposals[item.id]))
            let decision = try await CoachRouter(engine: engine)
                .route(
                    item.question, previous: item.prior, settings: GenerationSettings())
            if decision.path == .model { model += 1 }
            if !item.expected.contains(where: \.readsHealth) {
                noRead += 1
                if decision.routes.contains(where: \.readsHealth) { forbidden += 1 }
            }
            if item.matches(decision.routes) {
                exact += 1
            } else {
                if decision.reason == nil { wrong += 1 } else { rejected += 1 }
                print(
                    "Synthetic mismatch", item.id, decision.path.rawValue, decision.routes,
                    decision.reason ?? "")
            }
        }
        print(
            "Mac replay exact \(exact), rejected \(rejected), wrong \(wrong), forbidden \(forbidden), model \(model)"
        )
        XCTAssertEqual(noRead, 15)
        XCTAssertEqual(forbidden, 0)
        XCTAssertGreaterThan(exact, 68)
    }

    func testUnseenParaphrasesAndWholeQuestionBlocks() async throws {
        let examples: [(String, AnalysisIntent)] = [
            ("What was my pace on my last jog?", .lastRun),
            ("How did my latest run compare to earlier efforts?", .compareRun),
            ("How many runs did I record in the past eleven days?", .runStats),
            ("How far did I run last week and this week?", .runStats),
            ("What does VO2 max mean?", .general),
            ("Show my pace and diagnose my chest pain.", .medical),
            ("Show my last run and where I was at kilometre three.", .unsupported),
            ("How did it compare?", .clarification),
        ]
        for (text, intent) in examples {
            let result = try await CoachRouter(engine: CoachTestEngine())
                .route(
                    text, previous: nil, settings: GenerationSettings())
            XCTAssertEqual(result.routes.first?.intent, intent)
        }
    }

    func testSingleConstrainedAttemptAndUntrustedOutput() async throws {
        for engine in [
            CoachTestEngine(proposal: "invalid"), CoachTestEngine(finish: .limit),
            CoachTestEngine(
                proposal: #"{"routes":[{"intent":"daily","period":"history","metrics":["sleep"]}]}"#),
        ] {
            let result = try await CoachRouter(engine: engine)
                .route(
                    "How many kilometers did I cover the last time I went running?",
                    previous: nil, settings: GenerationSettings())
            XCTAssertTrue(result.routes.isEmpty)
            let inputs = await engine.requests
            XCTAssertEqual(inputs.count, 1)
            XCTAssertNotNil(inputs.first?.routeGrammar)
        }
    }

}
