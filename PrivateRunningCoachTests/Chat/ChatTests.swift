import XCTest

@testable import PrivateRunningCoach

private actor TestEngine: InferenceEngine {

    var requests: [ChatRequest] = []
    private let pauseFirst: Bool
    private var name = ""
    let started = AsyncStream<Void>.makeStream()

    init(pauseFirst: Bool) { self.pauseFirst = pauseFirst }

    func load(_ file: ModelFile, window: Int) -> LoadedModel {
        name = file.id
        return resize(window: window)
    }

    func resize(window: Int) -> LoadedModel {
        LoadedModel(name: name, context: window, backend: "Test", loadTime: 0)
    }

    func unload() { name = "" }

    func count(_ text: String) -> Int { text.count }

    func generate(_ request: ChatRequest, emit: @Sendable (GenerationEvent) -> Void) async throws {
        requests.append(request)
        if pauseFirst && requests.count == 1 {
            emit(.text("partial"))
            started.continuation.yield()
            try await Task.sleep(for: .seconds(30))
        }
        emit(.text("direct"))
        emit(.text(" answer"))
        emit(.finished(ResponseMetrics(generated: 2, finish: .end)))
    }

}

final class ChatTests: XCTestCase {

    @MainActor func testRelaunchRestoresOnlySafePreferences() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = URL.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appending(component: "test.gguf"))
        let store = ModelStore(folder: folder)
        let chat = ChatViewModel(engine: TestEngine(pauseFirst: false), store: store, defaults: defaults)
        chat.discover()
        await chat.operation?.value
        chat.load(try XCTUnwrap(chat.selected))
        await chat.operation?.value
        chat.systemPrompt = "Custom system prompt"
        chat.facts = "Private background"
        chat.draft = "Private question"
        chat.settings.maximum = 256
        chat.settings.temperature = 0.5
        chat.send()
        await chat.operation?.value
        let restored = ChatViewModel(store: store, defaults: defaults)
        restored.discover()
        await restored.operation?.value
        XCTAssertEqual(restored.settings, chat.settings)
        XCTAssertEqual(restored.selected, chat.selected)
        XCTAssertNil(restored.loaded)
        XCTAssertEqual(restored.systemPrompt, GenerationSettings.defaultPrompt)
        XCTAssertTrue(restored.facts.isEmpty && restored.turns.isEmpty && restored.draft.isEmpty)
        let saved = try XCTUnwrap(defaults.persistentDomain(forName: suite))
        XCTAssertEqual(Set(saved.keys), ["selectedModel", "maximum", "window", "temperature"])
    }

    @MainActor private func makeChat(_ engine: any InferenceEngine, reader: (any AnalysisReading)? = nil)
        async throws -> ChatViewModel
    {
        let folder = URL.temporaryDirectory.appending(component: UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appending(component: "test.gguf"))
        addTeardownBlock {
            try FileManager.default.removeItem(at: folder)
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        let chat = ChatViewModel(
            engine: engine, store: ModelStore(folder: folder), defaults: defaults, reader: reader)
        chat.discover()
        await chat.operation?.value
        XCTAssertNil(chat.loaded)
        chat.load(try XCTUnwrap(chat.selected))
        await chat.operation?.value
        return chat
    }

    @MainActor func testHealthOptInIsolationAndSessionReset() async throws {
        let engine = CoachTestEngine()
        let spy = CoachSpy()
        let chat = try await makeChat(engine, reader: spy)
        chat.snapshotChanged(available: true)
        XCTAssertFalse(chat.healthEnabled)
        chat.facts = "Manual only"
        chat.systemPrompt = "Custom only"
        chat.draft = "Normal turn"
        chat.send()
        await chat.operation?.value
        let before = await spy.snapshots
        XCTAssertEqual(before, 0)
        chat.draft = "Ordinary draft"
        chat.setHealthEnabled(true)
        XCTAssertTrue(chat.turns.isEmpty && chat.draft.isEmpty)
        chat.draft = "Analyze my last run."
        chat.send()
        await chat.operation?.value
        XCTAssertTrue(chat.turns.first?.dataUsed?.contains("160 bpm") == true)
        chat.draft = "How did it compare?"
        chat.send()
        await chat.operation?.value
        XCTAssertTrue(chat.turns.last?.answer.contains("19 s/km faster") == true)
        chat.snapshotChanged(available: true)
        XCTAssertTrue(chat.turns.isEmpty)
        chat.draft = "How did it compare?"
        chat.send()
        await chat.operation?.value
        XCTAssertNil(chat.turns.first?.dataUsed)
        chat.draft = "Health draft"
        chat.changeMode(.benchmark)
        XCTAssertFalse(chat.healthEnabled)
        chat.setHealthEnabled(true)
        XCTAssertFalse(chat.healthEnabled)
        chat.draft = "Alone"
        chat.send()
        await chat.operation?.value
        chat.changeMode(.normal)
        XCTAssertEqual(chat.draft, "Ordinary draft")
        XCTAssertEqual(chat.turns.map(\.question), ["Normal turn"])
        chat.send()
        await chat.operation?.value
        let calls = await engine.requests
        XCTAssertEqual(calls.count, 5)
        for request in calls[1...2] {
            XCTAssertTrue(request.history.isEmpty && request.facts.isEmpty)
            XCTAssertFalse(request.system.contains("Custom"))
            XCTAssertFalse(request.question.contains("Manual"))
        }
        XCTAssertTrue(calls[3].system.isEmpty && calls[3].history.isEmpty && calls[3].facts.isEmpty)
        XCTAssertEqual(calls[3].question, "Alone")
        XCTAssertEqual(calls[4].history.map(\.question), ["Normal turn"])
        XCTAssertEqual(calls[4].facts, "Manual only")
        XCTAssertEqual(calls[4].system, "Custom only")
        let after = await spy.snapshots
        XCTAssertEqual(after, 2)
        chat.setHealthEnabled(true)
        chat.newChat()
        XCTAssertFalse(chat.healthEnabled)
        XCTAssertTrue(chat.turns.isEmpty)
    }

    @MainActor func testPendingHealthReplyCannotSurviveInvalidation() async throws {
        for action in 0...4 {
            let engine = CoachTestEngine(pause: true)
            let chat = try await makeChat(engine, reader: CoachSpy())
            chat.snapshotChanged(available: true)
            chat.setHealthEnabled(true)
            chat.draft = "Analyze my last run."
            chat.send()
            for await _ in engine.started.stream { break }
            switch action {
            case 0: chat.snapshotChanged(available: false)
            case 1: chat.setHealthEnabled(false)
            case 2: chat.newChat()
            case 3: chat.changeMode(.benchmark)
            default: chat.suspend(memoryWarning: false)
            }
            await chat.operation?.value
            XCTAssertTrue(chat.turns.isEmpty && chat.draft.isEmpty)
            XCTAssertFalse(chat.busy)
            XCTAssertNil(chat.coachStage)
        }
    }

    @MainActor func testChecksIgnoreActiveSessionAndReader() async throws {
        let spy = CoachSpy()
        let chat = try await makeChat(CoachTestEngine(), reader: spy)
        chat.systemPrompt = "PRIVATE-CUSTOM"
        chat.facts = "PRIVATE-FACTS"
        chat.setHealthEnabled(true)
        chat.draft = "PRIVATE-DRAFT"
        chat.runChecks(.smoke)
        await chat.operation?.value
        let smoke = try XCTUnwrap(chat.checkReport)
        XCTAssertEqual(smoke.results.count, 3)
        XCTAssertTrue(smoke.results.allSatisfy { $0.exact && $0.syntheticFacts != nil && $0.answer != nil })
        XCTAssertTrue(smoke.results[1].syntheticFacts?.contains("19 s/km faster") == true)
        XCTAssertFalse(try CoachResources.encoded(smoke).contains("PRIVATE-"))
        chat.runChecks(.routing)
        await chat.operation?.value
        let routes = try XCTUnwrap(chat.checkReport)
        XCTAssertEqual(routes.results.count, 104)
        XCTAssertTrue(routes.results.allSatisfy { $0.syntheticFacts == nil && $0.answer == nil })
        XCTAssertTrue(routes.results.contains { $0.trace.routingTokens?.input == 40 })
        XCTAssertFalse(try CoachResources.encoded(routes).contains("PRIVATE-"))
        let reads = await spy.snapshots
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(chat.draft, "PRIVATE-DRAFT")
        XCTAssertTrue(chat.turns.isEmpty)
    }

    @MainActor func testCancelThenSendExcludesInterruptedPair() async throws {
        let engine = TestEngine(pauseFirst: true)
        let chat = try await makeChat(engine)
        chat.draft = "first"
        chat.send()
        for await _ in engine.started.stream { break }
        chat.changeMode(.benchmark)
        chat.newChat()
        chat.send()
        XCTAssertEqual(chat.mode, .normal)
        chat.stop()
        await chat.operation?.value
        XCTAssertEqual(chat.turns.first?.finish, .cancelled)
        XCTAssertEqual(chat.turns.first?.answer, "partial")
        chat.draft = "second"
        chat.send()
        await chat.operation?.value
        let requests = await engine.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests.last?.history.isEmpty == true)
        XCTAssertEqual(chat.turns.last?.answer, "direct answer")
        XCTAssertTrue(chat.turns.last?.complete == true)
        XCTAssertEqual(chat.turns.count, 2)
    }

    @MainActor func testHealthImportAndDeletionStayOutsideBothChatModes() async throws {
        let engine = TestEngine(pauseFirst: false)
        let chat = try await makeChat(engine)
        let folder = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let health = HealthViewModel(repository: HealthRepository(root: folder), model: chat)
        let file = try XCTUnwrap(
            Bundle(for: ChatTests.self).url(forResource: "SyntheticHealth", withExtension: "zip"))
        chat.systemPrompt = "Custom"
        chat.facts = "Manual context"
        chat.draft = "First"
        chat.send()
        await chat.operation?.value
        let model = try XCTUnwrap(chat.selected)
        health.requestImport()
        XCTAssertEqual(health.confirmation, .unload)
        health.confirmed(.unload)
        health.picked(.failure(CocoaError(.userCancelled)))
        XCTAssertNil(health.failure)
        XCTAssertNotNil(chat.loaded)
        health.requestImport()
        health.confirmed(.unload)
        health.picked(.success(file))
        await health.task?.value
        XCTAssertNotNil(health.report)
        XCTAssertNil(chat.loaded)
        XCTAssertEqual(chat.turns.map(\.question), ["First"])
        chat.load(model)
        await chat.operation?.value
        chat.draft = "Next"
        chat.send()
        await chat.operation?.value
        chat.changeMode(.benchmark)
        chat.draft = "Independent"
        chat.send()
        await chat.operation?.value
        let requests = await engine.requests
        XCTAssertEqual(requests.map(\.question), ["First", "Next", "Independent"])
        XCTAssertEqual(requests.map(\.facts), ["Manual context", "Manual context", ""])
        XCTAssertEqual(requests.map(\.system), ["Custom", "Custom", ""])
        XCTAssertEqual(requests.map { $0.history.map(\.question) }, [[], ["First"], []])
        health.requestImport()
        XCTAssertEqual(health.confirmation, .replace)
        health.confirmation = .delete
        health.confirmed(.delete)
        await health.task?.value
        XCTAssertNil(health.report)
        XCTAssertNotNil(chat.loaded)
        XCTAssertEqual(chat.selected, model)
        XCTAssertEqual(chat.turns.map(\.question), ["Independent"])
        XCTAssertEqual(chat.facts, "Manual context")
    }

    @MainActor func testModeIsolationNewChatAndChangedFacts() async throws {
        let engine = TestEngine(pauseFirst: false)
        let chat = try await makeChat(engine)
        chat.systemPrompt = "Custom"
        chat.facts = "old"
        chat.draft = "normal"
        chat.send()
        await chat.operation?.value
        chat.changeMode(.benchmark)
        XCTAssertTrue(chat.turns.isEmpty)
        chat.draft = "benchmark"
        chat.send()
        await chat.operation?.value
        chat.changeMode(.normal)
        chat.facts = "new"
        chat.draft = "follow up"
        chat.send()
        await chat.operation?.value
        let requests = await engine.requests
        XCTAssertEqual(requests[1].system, "")
        XCTAssertEqual(requests[1].facts, "")
        XCTAssertEqual(requests[2].history.map(\.question), ["normal"])
        XCTAssertEqual(requests[2].facts, "new")
        chat.changeWindow(1024)
        await chat.operation?.value
        chat.newChat()
        XCTAssertTrue(chat.facts.isEmpty)
        XCTAssertTrue(chat.turns.isEmpty)
        XCTAssertEqual(chat.systemPrompt, "Custom")
        XCTAssertEqual(chat.loaded?.context, 1024)
        chat.changeMode(.benchmark)
        XCTAssertTrue(chat.turns.isEmpty)
        chat.suspend(memoryWarning: true)
        await chat.operation?.value
        XCTAssertNil(chat.loaded)
        XCTAssertNotNil(chat.errorMessage)
    }

}
