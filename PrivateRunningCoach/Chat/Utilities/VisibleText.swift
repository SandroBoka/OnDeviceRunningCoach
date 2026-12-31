import Foundation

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
