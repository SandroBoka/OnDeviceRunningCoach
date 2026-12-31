import Foundation

/// A snapshot is prepared inside the repository's protected transaction directory.
/// The synchronous builder keeps recovery and deletion serialized with publication.
protocol HealthSnapshotSource: Sendable {
    func buildSnapshot(in folder: URL, progress: HealthProgressReporter) throws -> HealthSnapshot
}

protocol HealthRepositoryProtocol: HealthSummaryReading, AnalysisReading {
    func recover() async throws -> HealthReport?

    func replace(
        using source: any HealthSnapshotSource,
        progress: @escaping @Sendable (HealthProgress) -> Void
    ) async throws -> HealthReport

    func deleteAll() async throws
}
