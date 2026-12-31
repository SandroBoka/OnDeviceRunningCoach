import Foundation
import llama
import os

/// Owned exclusively by LlamaEngine. The model outlives every context and batch.
final class LlamaSession {

    static let batchSize = 32
    let tokenizer: QwenTokenizer
    let usesGPU: Bool
    private let model: OpaquePointer
    private(set) var context: OpaquePointer?

    private static let backend: Void = {
        #if targetEnvironment(simulator)
        // b13368 otherwise compiles Metal shaders even with zero GPU layers.
        setenv("GGML_METAL_DEVICES", "0", 1)
        #endif
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()

    init(file: ModelFile) throws {
        _ = Self.backend
        try Self.checkMemory()
        var params = llama_model_default_params()
        params.load_mode = LLAMA_LOAD_MODE_MMAP
        params.use_extra_bufts = false
        #if targetEnvironment(simulator)
        let gpu = false
        #else
        let gpu = llama_supports_gpu_offload()
        #endif
        params.n_gpu_layers = gpu ? -1 : 0
        params.progress_callback = { _, _ in !Task.isCancelled }

        // An empty device list disables opportunistic offload on a CPU-only run.
        var noDevice: OpaquePointer?
        let loaded = withUnsafeMutablePointer(to: &noDevice) { devices in
            if !gpu { params.devices = devices }
            return llama_model_load_from_file(file.url.path, params)
        }
        guard let loaded else {
            try Task.checkCancellation()
            throw CoachError("Qwen could not load. Check available memory and try again.")
        }
        guard let vocab = llama_model_get_vocab(loaded) else {
            llama_model_free(loaded)
            throw CoachError.tokenizer
        }
        model = loaded
        usesGPU = gpu
        tokenizer = QwenTokenizer(vocabulary: vocab)
    }

    deinit {
        discardContext()
        llama_model_free(model)
    }

    private static func checkMemory() throws {
        #if !targetEnvironment(simulator)
        let available = os_proc_available_memory()
        if available > 0 && available < 512 * 1024 * 1024 { throw CoachError.memory }
        #endif
    }

    func makeContext(window: Int) throws -> Int {
        discardContext()
        try Task.checkCancellation()
        try Self.checkMemory()
        guard GenerationSettings.windows.contains(window), window <= llama_model_n_ctx_train(model) else {
            throw CoachError("This context window is unsupported. Choose a smaller size.")
        }
        var params = llama_context_default_params()
        params.n_ctx = UInt32(window)
        params.n_batch = UInt32(Self.batchSize)
        params.n_ubatch = params.n_batch
        params.n_threads = Int32(min(4, max(1, ProcessInfo.processInfo.activeProcessorCount)))
        params.n_threads_batch = params.n_threads
        params.offload_kqv = usesGPU
        params.op_offload = usesGPU
        params.abort_callback = { _ in Task.isCancelled }
        guard let newContext = llama_init_from_model(model, params) else { throw CoachError.memory }
        context = newContext
        return Int(llama_n_ctx_seq(newContext))
    }

    func discardContext() {
        if let context {
            llama_free(context)
            self.context = nil
        }
    }

}

/// A batch belongs to exactly one context and is reused for every step in a turn.
final class TokenDecoder {

    private let context: OpaquePointer
    private let batch: OpaquePointer
    private var position: Int32 = 0

    init(context: OpaquePointer) throws {
        guard let batch = llama_batch_ext_init(context) else { throw CoachError.memory }
        self.batch = batch
        self.context = context
    }

    deinit { llama_batch_ext_free(batch) }

    func process(_ tokens: [Int32]) throws {
        for offset in stride(from: 0, to: tokens.count, by: LlamaSession.batchSize) {
            try Task.checkCancellation()
            llama_batch_ext_clear(batch)
            let end = min(offset + LlamaSession.batchSize, tokens.count)
            for i in offset..<end {
                let index = llama_batch_ext_add_token(batch, 0, tokens[i])
                guard index >= 0,
                    llama_batch_ext_set_pos(batch, index, &position),
                    llama_batch_ext_set_output_logits(batch, index, i == tokens.count - 1)
                else { throw CoachError.decode }
                position += 1
            }
            let status = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
            try Task.checkCancellation()
            guard status == 0 else { throw CoachError.decode }
        }
    }

}
