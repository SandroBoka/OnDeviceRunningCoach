import Foundation
import llama

/// Native calls are synchronous actor operations. A caller can cancel its Task
/// during a busy decode without having to enqueue a second operation on the actor.
actor LlamaEngine: InferenceEngine {

    private var session: LlamaSession?
    private var loaded: LoadedModel?

    func load(_ file: ModelFile, window: Int) throws -> LoadedModel {
        unload()
        let start = ProcessInfo.processInfo.systemUptime
        let input = try ModelIdentity.qwen.open(file.url)
        defer { try? input.close() }
        try ModelIdentity.qwen.verify(input)
        try Task.checkCancellation()
        let session = try LlamaSession(file: file)
        let size = try session.makeContext(window: window)
        try Task.checkCancellation()
        let info = LoadedModel(
            name: file.id, context: size, backend: session.usesGPU ? "Metal" : "CPU",
            loadTime: ProcessInfo.processInfo.systemUptime - start)
        self.session = session
        loaded = info
        return info
    }

    func resize(window: Int) throws -> LoadedModel {

        guard let session, let loaded else { throw CoachError.unloaded }

        do {
            let size = try session.makeContext(window: window)
            let info = LoadedModel(
                name: loaded.name, context: size, backend: loaded.backend, loadTime: loaded.loadTime)
            self.loaded = info
            return info
        } catch {
            unload()
            throw error
        }
    }

    func unload() {
        session = nil
        loaded = nil
    }

    func count(_ text: String) throws -> Int {

        guard let session else { throw CoachError.unloaded }

        return try session.tokenizer.encode(text, special: false).count
    }

    func generate(_ request: ChatRequest, emit: @Sendable (GenerationEvent) -> Void) throws {

        guard let session, let loaded else { throw CoachError.unloaded }

        let start = ProcessInfo.processInfo.systemUptime
        var metrics = ResponseMetrics()
        // Never reuse KV or recurrent state, even after cancellation or an error.
        defer {
            metrics.total = ProcessInfo.processInfo.systemUptime - start
            emit(.finished(metrics))
            session.discardContext()
        }
        do {
            try Task.checkCancellation()
            if session.context == nil {
                _ = try session.makeContext(window: request.settings.window)
            }

            guard let context = session.context else { throw CoachError.memory }

            let builder = ChatPromptBuilder(tokenize: session.tokenizer.encode)
            let prompt = try builder.prepare(
                request, context: min(Int(llama_n_ctx_seq(context)), loaded.context))
            metrics.usage = prompt.usage
            emit(.prompt(prompt.usage))
            let decoder = try TokenDecoder(context: context)
            try decoder.process(prompt.tokens)
            try sample(
                request.settings, grammar: request.routeGrammar, context: context, decoder: decoder,
                tokenizer: session.tokenizer,
                start: start, metrics: &metrics, emit: emit)
        } catch is CancellationError {
            metrics.finish = .cancelled
        } catch {
            metrics.finish = .failed
            throw error
        }
    }

    private func sample(
        _ settings: GenerationSettings, grammar: String?, context: OpaquePointer, decoder: TokenDecoder,
        tokenizer: QwenTokenizer, start: TimeInterval, metrics: inout ResponseMetrics,
        emit: @Sendable (GenerationEvent) -> Void
    ) throws {

        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else {
            throw CoachError.memory
        }

        defer { llama_sampler_free(sampler) }

        if let grammar {

            guard !grammar.isEmpty,
                let constraint = llama_sampler_init_grammar(
                    tokenizer.vocabulary, grammar, "root")
            else { throw CoachError.decode }

            // b13368's llama_sampler_sample applies the chain then accepts once, including grammar.
            llama_sampler_chain_add(sampler, constraint)
        }

        if settings.temperature == 0 {
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40))
            llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.95, 1))
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(Float(settings.temperature)))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(42))
        }

        var stream = UTF8Stream()
        var visible = VisibleText()
        var firstSample: TimeInterval?
        var lastSample: TimeInterval?
        defer {
            if let firstSample, let lastSample, lastSample > firstSample, metrics.generated > 1 {
                metrics.tokensPerSecond = Double(metrics.generated - 1) / (lastSample - firstSample)
            }
        }

        func publish(_ text: String) {

            guard !text.isEmpty else { return }

            if metrics.firstText == nil { metrics.firstText = ProcessInfo.processInfo.systemUptime - start }
            emit(.text(text))
        }

        for index in 0..<settings.maximum {
            try Task.checkCancellation()
            let token = llama_sampler_sample(sampler, context, -1)
            try Task.checkCancellation()

            guard token >= 0 else { throw CoachError.decode }

            if llama_vocab_is_eog(tokenizer.vocabulary, token) {
                metrics.finish = .end
                break
            }

            let now = ProcessInfo.processInfo.systemUptime
            firstSample = firstSample ?? now
            lastSample = now
            metrics.generated += 1
            let bytes = try tokenizer.bytes(for: token)
            try publish(visible.accept(stream.append(bytes)))

            if index + 1 == settings.maximum {
                metrics.finish = .limit
                break
            }

            try decoder.process([token])
        }
        publish(visible.finish())
    }

}
