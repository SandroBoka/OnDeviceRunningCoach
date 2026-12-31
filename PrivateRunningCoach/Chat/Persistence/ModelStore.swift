import Foundation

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
