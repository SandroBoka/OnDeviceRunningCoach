import CryptoKit
import Foundation

struct ModelFile: Identifiable, Equatable, Sendable {

    let url: URL
    let bytes: Int64
    var id: String { url.lastPathComponent }

}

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

actor ModelStore {

    private let folder: URL
    private let identity: ModelIdentity
    private let capacity: @Sendable (URL) throws -> Int64
    private let files = FileManager.default

    init(
        folder: URL = URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory),
        identity: ModelIdentity = .qwen,
        capacity: @escaping @Sendable (URL) throws -> Int64 = ModelStore.availableSpace
    ) {
        self.folder = folder
        self.identity = identity
        self.capacity = capacity
    }

    private static func availableSpace(at url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])
        if let available = values.volumeAvailableCapacityForImportantUsage { return available }
        if let available = values.volumeAvailableCapacity { return Int64(available) }
        throw CoachError("Free space could not be checked. Try again.")
    }

    private func prepareFolder() throws {
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
    }

    func discover() throws -> [ModelFile] {
        try prepareFolder()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let urls = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
        return
            try urls.compactMap { url -> ModelFile? in
                let name = url.lastPathComponent
                if name.hasPrefix(".coach-"), url.pathExtension == "partial",
                    UUID(uuidString: String(url.deletingPathExtension().lastPathComponent.dropFirst(7)))
                        != nil
                {
                    try? files.removeItem(at: url)
                    return nil
                }
                guard url.pathExtension.lowercased() == "gguf" else { return nil }
                let values = try url.resourceValues(forKeys: keys)
                guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize
                else { return nil }
                return ModelFile(url: url, bytes: Int64(size))
            }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    func install(from source: URL, progress: @Sendable (Double) -> Void) throws -> ModelFile {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let input = try identity.open(source)
        defer { try? input.close() }
        try prepareFolder()
        guard try capacity(folder) >= identity.bytes + 64 * 1024 * 1024 else {
            throw CoachError("Not enough storage. Free at least 2.9 GB for a safe local copy.")
        }
        let destination = folder.appending(component: source.lastPathComponent)
        let temporary = folder.appending(component: ".coach-\(UUID()).partial")
        guard files.createFile(atPath: temporary.path, contents: nil) else {
            throw CoachError("Could not create a local model file.")
        }
        defer { try? files.removeItem(at: temporary) }
        let output = try FileHandle(forWritingTo: temporary)
        do {
            try identity.verify(input, writingTo: output, progress: progress)
            try output.synchronize()
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        try Task.checkCancellation()
        // Same-directory rename commits the fully verified file in one atomic operation.
        guard rename(temporary.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return ModelFile(url: destination, bytes: identity.bytes)
    }

    func delete(_ file: ModelFile) throws {
        guard try discover().contains(file) else { throw CoachError("Local copy no longer available.") }
        try files.removeItem(at: file.url)
    }

}
