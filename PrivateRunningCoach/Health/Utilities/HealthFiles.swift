import Foundation

enum HealthFiles {
    static func prepare(_ directory: URL) throws {
        var url = directory
        let files = FileManager.default
        try files.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    static func checkSpace(_ directory: URL, bytes: Int64 = 0) throws {
        let values = try directory.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])

        guard
            let space = values.volumeAvailableCapacityForImportantUsage
                ?? values.volumeAvailableCapacity.map(Int64.init),
            space > bytes + 128 * 1024 * 1024
        else { throw HealthFailure.space }

    }
}
