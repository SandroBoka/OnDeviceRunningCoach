import Foundation
import llama

/// The vocabulary pointer is borrowed from the engine's resident model.
struct QwenTokenizer {

    // The pinned GGUF's base vocabulary ends immediately before <|endoftext|>.
    private let firstSpecialToken: Int32 = 248_044

    let vocabulary: OpaquePointer

    func encode(_ text: String, special: Bool) throws -> [Int32] {
        let tokens = try tokenize(text, special: special)
        // parse_special=false still recognizes user-defined tokens in b13368.
        // Split their opening bracket from the rest without changing the text.

        guard !special, tokens.contains(where: { $0 >= firstSpecialToken }) else { return tokens }

        var result: [Int32] = []
        var run = ""
        for character in text {
            if character == "<" || character == "[" {
                result += try tokenize(run, special: false)
                result += try tokenize(String(character), special: false)
                run = ""
            } else {
                run.append(character)
            }
        }
        result += try tokenize(run, special: false)

        guard result.allSatisfy({ $0 < firstSpecialToken }) else {
            throw CoachError("This message contains an unsupported control token.")
        }

        return result
    }

    private func tokenize(_ text: String, special: Bool) throws -> [Int32] {

        guard !text.isEmpty else { return [] }

        let size = text.utf8.count

        guard size <= 1_048_576 else { throw CoachError.tokenizer }

        var tokens = [Int32](repeating: 0, count: size)
        let count = text.withCString {
            llama_tokenize(vocabulary, $0, Int32(size), &tokens, Int32(size), false, special)
        }

        guard count >= 0 else { throw CoachError.tokenizer }

        return Array(tokens.prefix(Int(count)))
    }

    func bytes(for token: Int32) throws -> [UInt8] {
        var buffer = [CChar](repeating: 0, count: 128)
        var count = llama_token_to_piece(vocabulary, token, &buffer, 128, 0, true)
        if count < 0 && count > -65536 {
            buffer = [CChar](repeating: 0, count: Int(-count))
            count = llama_token_to_piece(vocabulary, token, &buffer, -count, 0, true)
        }

        guard count >= 0 else { throw CoachError.decode }

        return buffer.prefix(Int(count)).map(UInt8.init(bitPattern:))
    }

}
