import Foundation

/// Converts one Apple Health export to normalized summaries on the repository actor.
struct HealthImportService: HealthSnapshotSource {

    let file: URL
    let period: HealthPeriod

    func buildSnapshot(in folder: URL, progress: HealthProgressReporter) throws -> HealthSnapshot {
        let files = FileManager.default
        let scratch = folder.appending(path: "staging", directoryHint: .isDirectory)
        try HealthFiles.prepare(scratch)
        let xml: URL
        do {
            xml = try HealthArchive(progress: progress).stage(file, in: scratch)
        } catch {

            if error is CancellationError { throw error }

            throw HealthFailure.classify(error, fallback: .unavailable)
        }
        let result = try autoreleasepool {
            let samples = try SampleStore(at: scratch.appending(component: "observations.sqlite"))
            let parser = HealthXMLParser(
                samples: samples, period: period, directory: scratch, progress: progress)
            let parsed = try parser.parse(xml)
            try files.removeItem(at: xml)
            return try HealthAggregation.summarize(parsed, samples: samples, progress: progress)
        }
        // Never publish a folder containing a temporary XML or sample database.
        try files.removeItem(at: scratch)
        return result
    }

}

/// Keep the file-based entry point with the importer. Other sources can use the
/// same repository transaction without knowing anything about ZIP or XML.
extension HealthRepositoryProtocol {

    func replace(
        from file: URL, period: HealthPeriod,
        progress: @escaping @Sendable (HealthProgress) -> Void = { _ in }
    ) async throws -> HealthReport {
        let source = HealthImportService(file: file, period: period)
        return try await replace(using: source, progress: progress)
    }

}
