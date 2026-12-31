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

    @ObservationIgnored private let engine: any InferenceEngine
    @ObservationIgnored private let store: ModelStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let factsProvider: (any SessionFactsProvider)?
    @ObservationIgnored private(set) var operation: Task<Void, Never>?
    @ObservationIgnored private var releaseAfterOperation = false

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

    init(engine: any InferenceEngine = LlamaEngine(), store: ModelStore = ModelStore(),
         defaults: UserDefaults = .standard, factsProvider: (any SessionFactsProvider)? = nil) {
        self.engine = engine
        self.store = store
        self.defaults = defaults
        self.factsProvider = factsProvider
        settings = GenerationSettings(defaults: defaults)
    }

    var busy: Bool { activity != nil }
    var status: String {
        if stopping { return "Stopping" }
        if let activity { return activity.rawValue }
        if errorMessage != nil { return "Error" }
        return loaded == nil ? "Idle" : "Ready"
    }
    var canSend: Bool {
        loaded != nil && !busy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
                let (updates, sink) = AsyncStream<Double>.makeStream(bufferingPolicy: .bufferingNewest(1))
                let listener = Task {
                    for await value in updates { self.progress = value }
                }
                defer { sink.finish() }
                do {
                    let file = try await self.store.install(from: url) { sink.yield($0) }
                    try await self.refresh(preferred: file.id)
                } catch {
                    listener.cancel()
                    throw error
                }
                sink.finish()
                await listener.value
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

    func deleteConfirmed() {
        guard !busy, loaded == nil, let file = pendingDeletion else { return }
        pendingDeletion = nil
        perform(.deleting) {
            try await self.store.delete(file)
            try await self.refresh(preferred: self.selected?.id)
        }
    }

    func changeMode(_ newMode: ChatMode) {
        guard !busy, mode != newMode else { return }
        swap(&turns, &otherTurns)
        swap(&draft, &otherDraft)
        mode = newMode
        metrics = ResponseMetrics()
        errorMessage = nil
    }

    func newChat() {
        guard !busy else { return }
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
        } catch { /* The editor may have changed, closed or unloaded its model. */ }
    }

    func send() {
        guard canSend else { return }
        let background = mode == .normal ? [facts, factsProvider?.facts() ?? ""].filter { !$0.isEmpty }.joined(separator: "\n") : ""
        let request = ChatRequest(mode: mode, question: draft, settings: settings,
                                  system: systemPrompt, facts: background, history: turns)
        let turn = Turn(question: draft)
        turns.append(turn)
        draft = ""
        metrics = ResponseMetrics()
        perform(.generating) {
            let (events, sink) = AsyncStream<GenerationEvent>.makeStream()
            let listener = Task {
                for await event in events where self.turns.last?.id == turn.id {
                    self.receive(event)
                }
            }
            do {
                try await self.engine.generate(request) { sink.yield($0) }
                sink.finish()
                await listener.value
            } catch {
                sink.finish()
                await listener.value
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
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
    }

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
