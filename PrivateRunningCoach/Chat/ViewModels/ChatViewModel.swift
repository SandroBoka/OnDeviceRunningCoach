import Foundation
import Observation
import UIKit

@MainActor @Observable
final class ChatViewModel {

    enum Sheet: String, Identifiable {
        case models, settings, diagnostics
        var id: String { rawValue }
    }

    enum Activity: String {
        case discovering = "Checking files"
        case importing = "Importing"
        case loading = "Loading"
        case generating = "Generating"
        case unloading = "Unloading"
        case deleting = "Deleting"
    }

    @ObservationIgnored private(set) var operation: Task<Void, Never>?
    @ObservationIgnored private var releaseAfterOperation = false

    private let engine: any InferenceEngine
    private let store: ModelStore
    private let defaults: UserDefaults
    private let factsProvider: (any SessionFactsProvider)?
    private let reader: (any AnalysisReading)?
    private var ordinaryTurns: [Turn] = []
    private var ordinaryDraft = ""
    private var coachContext: CoachContext?
    private(set) var healthEnabled = false
    private(set) var snapshotAvailable = false
    private(set) var coachStage: CoachStage?
    #if DEBUG
    private(set) var checkStatus: String?
    private(set) var checkReport: CoachChecks.Report?
    #endif

    private(set) var activity: Activity?
    private(set) var models: [ModelFile] = []
    private(set) var selected: ModelFile?
    private(set) var loaded: LoadedModel?
    private(set) var progress = 0.0
    private(set) var stopping = false
    private(set) var factTokens: Int?
    private(set) var metrics = ResponseMetrics()
    private(set) var mode: ChatMode = .normal
    private(set) var turns: [Turn] = []
    private var otherTurns: [Turn] = []
    private var otherDraft = ""
    var sheet: Sheet?
    var choosingFile = false
    var confirmingReset = false
    var pendingDeletion: ModelFile?
    var errorMessage: String?
    var draft = ""
    var systemPrompt = GenerationSettings.defaultPrompt
    var facts = "" {
        didSet { factTokens = nil }
    }
    var settings: GenerationSettings {
        didSet { settings.save(to: defaults) }
    }

    init(
        engine: any InferenceEngine = LlamaEngine(), store: ModelStore = ModelStore(),
        defaults: UserDefaults = .standard, factsProvider: (any SessionFactsProvider)? = nil,
        reader: (any AnalysisReading)? = nil
    ) {
        self.engine = engine
        self.store = store
        self.defaults = defaults
        self.factsProvider = factsProvider
        self.reader = reader
        settings = GenerationSettings(defaults: defaults)
    }

    var busy: Bool { activity != nil }
    var canReset: Bool { !busy || coachStage != nil }
    var status: String {

        if stopping { return "Stopping" }

        if let coachStage { return coachStage.rawValue }

        if let activity { return activity.rawValue }

        if errorMessage != nil { return "Error" }

        return loaded == nil ? "Idle" : "Ready"
    }
    var canSend: Bool {
        loaded != nil && !busy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func present(_ destination: Sheet) {

        guard !busy else { return }

        sheet = destination
    }

    func discover() {

        guard !busy, loaded == nil else { return }

        perform(.discovering) {
            try await self.refresh(preferred: self.defaults.string(forKey: "selectedModel"))
        }
    }

    private func refresh(preferred: String?) async throws {
        models = try await store.discover()
        select(models.first { $0.id == preferred } ?? models.first)
    }

    private func select(_ file: ModelFile?) {
        selected = file
        defaults.set(file?.id, forKey: "selectedModel")
    }

    func importResult(_ result: Result<URL, Error>) {

        guard !busy, loaded == nil else { return }

        switch result {
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { errorMessage = error.localizedDescription }
        case .success(let url):
            progress = 0
            perform(.importing) {
                let file = try await self.withUpdates(receive: { self.progress = $0 }) { report in
                    try await self.store.install(from: url, progress: report)
                }
                try await self.refresh(preferred: file.id)
            }
        }
    }

    func load(_ file: ModelFile) {

        guard !busy, loaded == nil, models.contains(file) else { return }

        select(file)
        perform(.loading) {
            self.loaded = try await self.engine.load(file, window: self.settings.window)
        }
    }

    func changeWindow(_ window: Int) {

        guard !busy, settings.window != window, GenerationSettings.windows.contains(window) else { return }

        settings.window = window

        guard loaded != nil else { return }

        loaded = nil
        perform(.loading) {
            self.loaded = try await self.engine.resize(window: window)
        }
    }

    func unload() {

        guard !busy else { return }

        perform(.unloading) { await self.releaseModel() }
    }

    func deleteConfirmed(_ file: ModelFile) {

        guard !busy, loaded == nil else { return }

        pendingDeletion = nil
        perform(.deleting) {
            try await self.store.delete(file)
            try await self.refresh(preferred: self.selected?.id)
        }
    }

    func changeMode(_ newMode: ChatMode) {

        guard canReset, mode != newMode else { return }

        setHealthEnabled(false)
        swap(&turns, &otherTurns)
        swap(&draft, &otherDraft)
        mode = newMode
        metrics = ResponseMetrics()
        errorMessage = nil
    }

    func newChat() {

        guard canReset else { return }

        setHealthEnabled(false)
        // Every native context is discarded after its turn, including failed turns.
        turns = []
        otherTurns = []
        draft = ""
        otherDraft = ""
        facts = ""
        errorMessage = nil
        metrics = ResponseMetrics()
    }

    func countFacts() async {
        let input = facts

        guard loaded != nil, !input.isEmpty else { return }

        do {
            try await Task.sleep(for: .milliseconds(200))
            let count = try await engine.count(input)

            guard !Task.isCancelled, facts == input, loaded != nil else { return }

            factTokens = count
        } catch is CancellationError {
            // The editor changed or closed during the debounce interval.
        } catch {
            if !Task.isCancelled, facts == input, loaded != nil {
                errorMessage = error.localizedDescription
            }
        }
    }

    private var backgroundFacts: String {

        guard mode == .normal else { return "" }

        return [facts, factsProvider?.facts() ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    func send() {

        guard canSend else { return }

        if healthEnabled {
            sendCoachQuestion()
            return
        }

        let request = ChatRequest(
            mode: mode, question: draft, settings: settings,
            system: systemPrompt, facts: backgroundFacts, history: turns)
        let turn = Turn(question: draft)
        turns.append(turn)
        draft = ""
        metrics = ResponseMetrics()
        perform(.generating) {
            do {
                try await self.withUpdates(receive: { event in
                    if self.turns.last?.id == turn.id { self.receive(event) }
                }) { emit in
                    try await self.engine.generate(request, emit: emit)
                }
            } catch {
                let reason: FinishReason = error is CancellationError ? .cancelled : .failed
                self.turns[self.turns.count - 1].finish = reason
                self.metrics.finish = reason
                throw error
            }
        }
    }

    private func receive(_ event: GenerationEvent) {
        let index = turns.count - 1
        switch event {
        case .prompt(let usage): metrics.usage = usage
        case .text(let piece): turns[index].answer += piece
        case .finished(let result):
            metrics = result
            turns[index].finish = result.finish
        }
    }

    func retry(_ turn: Turn) {

        guard !busy, draft.isEmpty else { return }

        draft = turn.question
        errorMessage = nil
    }

    func copy(_ text: String) {

        guard !healthEnabled else { return }

        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
    }

    func setHealthEnabled(_ enabled: Bool) {

        guard canReset, mode == .normal, enabled != healthEnabled, reader != nil else { return }

        if enabled {
            ordinaryTurns = turns
            ordinaryDraft = draft
            turns = []
            draft = ""
        } else {
            clearCoachSession()
            turns = ordinaryTurns
            draft = ordinaryDraft
            ordinaryTurns = []
            ordinaryDraft = ""
        }
        healthEnabled = enabled
        errorMessage = nil
        metrics = ResponseMetrics()
    }

    func snapshotChanged(available: Bool) {
        snapshotAvailable = available
        if healthEnabled { clearCoachSession() }
    }

    private func clearCoachSession() {
        if coachStage != nil { stop() }
        coachStage = nil
        coachContext = nil
        turns = []
        draft = ""
    }

    private func sendCoachQuestion() {

        guard let reader, mode == .normal else { return }

        let pipeline = CoachPipeline(engine: engine, reader: reader)
        let turn = Turn(question: draft)
        let prior = coachContext
        let settings = self.settings
        coachContext = nil
        turns.append(turn)
        draft = ""
        coachStage = .routing
        perform(.generating) {
            defer { self.coachStage = nil }
            do {
                let reply = try await self.withUpdates(receive: { stage in
                    if self.turns.last?.id == turn.id { self.coachStage = stage }
                }) { report in
                    try await pipeline.run(
                        turn.question, previous: prior, settings: settings, progress: report)
                }

                if let revision = reply.revision, !(await reader.isCurrent(revision)) {
                    throw AnalysisError.staleSnapshot
                }

                try Task.checkCancellation()

                guard self.healthEnabled, self.turns.last?.id == turn.id else { return }

                self.coachContext = reply.context
                self.turns[self.turns.count - 1].answer = reply.answer
                self.turns[self.turns.count - 1].dataUsed = reply.dataUsed
                self.turns[self.turns.count - 1].finish = .end
            } catch {

                guard self.healthEnabled, self.turns.last?.id == turn.id else { return }

                if Task.isCancelled || error is CancellationError {
                    self.turns.removeLast()
                    return
                }

                if case AnalysisError.staleSnapshot = error {
                    self.clearCoachSession()
                } else {
                    self.turns[self.turns.count - 1].finish = .failed
                }
                self.errorMessage = "The local analysis could not finish. Check your snapshot and try again."
            }
        }
    }

    #if DEBUG
    func runChecks(_ kind: CoachChecks.Kind) {

        guard !busy, loaded != nil else { return }

        let checks = CoachChecks(engine: engine)
        let settings = self.settings
        checkReport = nil
        checkStatus = "Starting checks"
        perform(.generating) {
            defer { self.checkStatus = nil }
            let report = try await self.withUpdates(receive: { self.checkStatus = $0 }) { progress in
                try await checks.run(kind, settings: settings, progress: progress)
            }
            try Task.checkCancellation()
            self.checkReport = report
        }
    }
    #endif

    func stop() {

        guard activity == .generating || activity == .importing || activity == .loading else { return }

        stopping = true
        operation?.cancel()
    }

    func suspend(memoryWarning: Bool) {
        if busy {
            releaseAfterOperation = true
            stop()
        } else if loaded != nil {
            unload()
        }
        if memoryWarning { errorMessage = CoachError.memory.localizedDescription }
    }

    private func releaseModel() async {
        await engine.unload()
        loaded = nil
        factTokens = nil
    }

    /// Keep the producer in the cancellable task. Drain its ordered updates on the
    /// main actor before a new operation can start, even if the producer fails.
    private func withUpdates<Event: Sendable, Output: Sendable>(
        receive: @escaping (Event) -> Void,
        work: (@escaping @Sendable (Event) -> Void) async throws -> Output
    ) async throws -> Output {
        let (events, sink) = AsyncStream<Event>.makeStream()
        let listener = Task {
            for await event in events { receive(event) }
        }
        let result: Result<Output, Error>
        do {
            result = .success(try await work { sink.yield($0) })
        } catch {
            result = .failure(error)
        }
        sink.finish()
        await listener.value
        return try result.get()
    }

    /// Keep conflicting actions disabled until native cleanup and event delivery both finish.
    private func perform(_ activity: Activity, work: @escaping @MainActor () async throws -> Void) {

        guard !busy else { return }

        errorMessage = nil
        self.activity = activity
        operation = Task {
            do {
                try await work()
            } catch is CancellationError {
                // User cancellation is a normal completion path.
            } catch {
                self.errorMessage = error.localizedDescription
            }
            if self.releaseAfterOperation || (Task.isCancelled && activity == .loading) {
                await self.releaseModel()
                self.releaseAfterOperation = false
            }
            self.stopping = false
            self.activity = nil
            self.operation = nil
        }
    }

}
