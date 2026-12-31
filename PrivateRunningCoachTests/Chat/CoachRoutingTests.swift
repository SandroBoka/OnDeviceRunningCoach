import XCTest

@testable import PrivateRunningCoach

actor CoachTestEngine: InferenceEngine {

    let started = AsyncStream<Void>.makeStream()
    private(set) var requests: [ChatRequest] = []
    private let proposal: String
    private let answer: String
    private let finish: FinishReason
    private let pause: Bool
    private let duringGeneration: @Sendable () async -> Void

    init(
        proposal: String = #"{"routes":[{"intent":"last_run","period":"latest","metrics":["distance"]}]}"#,
        answer: String = "The run covered 5.00 km.", finish: FinishReason = .end, pause: Bool = false,
        duringGeneration: @escaping @Sendable () async -> Void = {}
    ) {
        self.proposal = proposal
        self.answer = answer
        self.finish = finish
        self.pause = pause
        self.duringGeneration = duringGeneration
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
        await duringGeneration()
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
        XCTAssertEqual(wrong, 0)
        XCTAssertEqual(exact, bank.count)
        XCTAssertGreaterThan(model, 0)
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

    func testOperatorsHistoryAndTwoBoundPeriods() async throws {
        let example = SyntheticAnalysis.example
        let now = HealthTime.advance(example.snapshot.lastDay, days: 15)

        func requests(_ text: String) throws -> [AnalysisRequest] {
            try CoachScope.resolve(text, previous: nil).map { try $0.request(now: now) }
        }

        let plan = try XCTUnwrap(
            requests("Use my last 45 days of training to design a two-week running schedule.").first)
        XCTAssertEqual(plan.planDays, 14)
        XCTAssertEqual(plan.history, .rolling(45, .days))
        let two = try requests("How far did I run last week and this week?")
        XCTAssertEqual(two.map(\.history), [.previousWeek, .thisWeek])
        XCTAssertEqual(two.map(\.metrics), [[.distance], [.distance]])
        let daily = try requests("Give me my resting pulse yesterday and my step total this week.")
        XCTAssertEqual(daily.map(\.metrics), [[.restingHR], [.steps]])
        XCTAssertEqual(daily.map(\.history), [.relativeDay(now, offset: -1), .thisWeek])
        XCTAssertThrowsError(try requests("What was my peak running power on my last run?"))
        XCTAssertThrowsError(try requests("How has my HRV changed over the last 14 days?"))
        XCTAssertEqual(try requests("What was my max pulse during my last jog?").first?.metrics, [.maxHR])
        XCTAssertEqual(try requests("How many runs did I record last month?").first?.selection, .count)
        let service = AnalysisService(reader: example)
        let stale = try await service.analyze(
            requests("How far did I run yesterday?"), snapshot: example.snapshot)
        XCTAssertEqual(stale.first?.status, .unavailable)
        XCTAssertNil(stale.first?.coverage?.actual)
        let exact = try await service.analyze(
            requests("How far did I run on 2026-03-02?"), snapshot: example.snapshot)
        XCTAssertEqual(exact.first?.groups.first?.fact(.distance)?.value, 4.5)
    }

    func testShortestTimeAndFastestPaceCanDiffer() async throws {
        let example = SyntheticAnalysis.example
        var rows = Array(example.workouts.prefix(2))
        rows[0].active = 1800
        rows[0].distance = 4.9
        rows[1].active = 1810
        rows[1].distance = 5.1
        let reader = SyntheticAnalysis(snapshot: example.snapshot, workouts: rows, days: [])
        let results = try await AnalysisService(reader: reader)
            .analyze(
                [.init(.fiveK, selection: .shortestFiveK), .init(.fiveK)], snapshot: reader.snapshot)
        XCTAssertEqual(results[0].groups.last?.date, "2026-03-01")
        XCTAssertEqual(results[1].groups.last?.date, "2026-03-02")
    }

    func testNegationsAndOnlyMissingPartsOfFollowUps() async throws {
        let now = SyntheticAnalysis.example.snapshot.lastDay
        let last = try XCTUnwrap(
            CoachScope.resolve("Analyze my last run without showing my heart rate.", previous: nil).first)
        XCTAssertEqual(try last.request(now: now).metrics, [.distance, .active, .pace])
        let pace = try XCTUnwrap(CoachScope.resolve("What was my pace on my last run?", previous: nil).first)
        let comparison = try XCTUnwrap(CoachScope.resolve("How did it compare?", previous: pace).first)
        XCTAssertEqual(try comparison.request(now: now).metrics, [.pace])
        let days = try CoachScope.resolve("How far did I run on 2026-03-01 and 2026-03-07?", previous: nil)
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days.map { $0.exact.first?.day }, [1, 7])
        XCTAssertThrowsError(try CoachScope.resolve("What about my pulse on that run?", previous: days.first))
        let previous = CoachContext(question: "Analyze my last run.", scope: last, revision: UUID())
        let engine = CoachTestEngine()
        _ = try await CoachRouter(engine: engine)
            .route("And how far did I run yesterday?", previous: previous, settings: GenerationSettings())
        let calls = await engine.requests
        XCTAssertFalse(calls.contains { $0.question.contains(previous.question) })
    }

}
