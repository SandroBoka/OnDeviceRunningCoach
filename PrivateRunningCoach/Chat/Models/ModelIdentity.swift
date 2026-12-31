import CryptoKit
import Foundation

/// This release supports exactly the benchmarked weights, including renamed copies.
struct ModelIdentity: Sendable {

    let bytes: Int64
    let sha256: String
    static let qwen = ModelIdentity(
        bytes: 2_740_937_888,
        sha256: "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4"
    )

    func open(_ url: URL) throws -> FileHandle {

        guard url.pathExtension.lowercased() == "gguf" else {
            throw CoachError("Select a .gguf file in Files.")
        }

        let file = try FileHandle(forReadingFrom: url)
        do {
            let header = try file.read(upToCount: 8)

            guard header == Data([0x47, 0x47, 0x55, 0x46, 3, 0, 0, 0]) else {
                throw CoachError("Invalid GGUF v3 header. Check that the file is fully downloaded.")
            }

            guard try file.seekToEnd() == UInt64(bytes) else {
                throw CoachError("Unexpected file size. Select the complete Qwen3.5-4B-Q4_K_M.gguf.")
            }

            try file.seek(toOffset: 0)
            return file
        } catch {
            try? file.close()
            throw error
        }
    }

    /// Hash as we copy. Reuse this check at load time for files seeded outside the app.
    func verify(
        _ input: FileHandle, writingTo output: FileHandle? = nil,
        progress: @Sendable (Double) -> Void = { _ in }
    ) throws {
        var hash = SHA256()
        var copied: Int64 = 0
        while copied < bytes {
            try Task.checkCancellation()
            try autoreleasepool {

                guard let data = try input.read(upToCount: 4 * 1024 * 1024), !data.isEmpty else {
                    throw CoachError("The file ended before the copy finished.")
                }

                hash.update(data: data)
                try output?.write(contentsOf: data)
                copied += Int64(data.count)
            }
            progress(Double(copied) / Double(bytes))
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()

        guard copied == bytes, digest == sha256 else {
            throw CoachError(
                "Checksum mismatch. Only the verified Unsloth Qwen3.5 4B Q4_K_M file is supported.")
        }

    }

}
