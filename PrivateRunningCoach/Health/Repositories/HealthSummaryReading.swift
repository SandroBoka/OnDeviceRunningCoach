import Foundation

/// Query surface for summary readers. The file format and transient observations
/// are deliberately absent from this interface.
protocol HealthSummaryReading: Sendable {
    var pageSize: Int { get }

    func report() async throws -> HealthReport?

    func workouts(sport: String?, on date: Date?, offset: Int) async throws -> [HealthWorkout]

    func days(through date: Date?, offset: Int) async throws -> [HealthDay]
}
