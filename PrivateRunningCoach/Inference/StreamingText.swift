import Foundation

/// A token boundary can occur anywhere inside a Unicode scalar.
struct UTF8Stream {

    private var pending: [UInt8] = []

    mutating func append(_ bytes: [UInt8]) -> String {
        pending.append(contentsOf: bytes)
        var boundary = pending.count
        if let start = pending.lastIndex(where: { $0 & 0xC0 != 0x80 }) {
            let lead = pending[start]
            let length =
                switch lead {
                case 0xC2...0xDF: 2
                case 0xE0...0xEF: 3
                case 0xF0...0xF4: 4
                default: 1
                }
            if pending.count - start < length { boundary = start }
        }
        let text = String(decoding: pending.prefix(boundary), as: UTF8.self)
        pending.removeFirst(boundary)
        return text
    }

}

/// Fail closed if a model unexpectedly emits a reasoning delimiter, even in pieces.
struct VisibleText {

    private var suffix = ""
    private let delimiters = ["<think>", "</think>"]

    mutating func accept(_ piece: String) throws -> String {
        let combined = suffix + piece
        if delimiters.contains(where: combined.contains) {
            throw CoachError("The model attempted to switch to thinking mode. Please retry.")
        }
        suffix = ""
        if let index = combined.lastIndex(of: "<") {
            let tail = String(combined[index...])
            if delimiters.contains(where: { $0.hasPrefix(tail) }) {
                suffix = tail
                return String(combined[..<index])
            }
        }
        return combined
    }

    mutating func finish() -> String {
        defer { suffix = "" }
        return suffix
    }

}
