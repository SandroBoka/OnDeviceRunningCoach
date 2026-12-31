import Foundation
import llama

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
