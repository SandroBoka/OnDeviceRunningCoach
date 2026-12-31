import Foundation

enum AnalysisError: Error {
    case invalidDates, staleSnapshot
}

/// The revision is an in-memory publication token. It never enters an analysis result.
struct AnalysisSnapshot: Sendable {

    let revision: UUID
    let firstDay: Date
    let lastDay: Date
    let timeZone: String
    let sports: Set<String>

    var allowedSports: [String] {
        sports.union(["Running", "Cycling"]).sorted()
    }

}

extension AnalysisSnapshot {

    init(_ report: HealthReport, revision: UUID) {
        self.revision = revision
        firstDay = report.firstDay
        lastDay = report.lastDay
        timeZone = report.timeZone
        sports = Set(report.sports.keys)
    }

}

struct AnalysisQuery: Sendable {

    let revision: UUID
    let workouts: Range<Date>?
    let sport: String?
    let allSportsFrom: Date?
    let latestOnly: Bool
    let days: Range<Date>?

    init(
        request: AnalysisRequest, revision: UUID, dates: AnalysisDates, range: Range<Date>
    ) {
        self.revision = revision
        workouts = request.intent == .daily ? nil : range
        sport = request.intent == .activity ? request.sport : "Running"
        allSportsFrom = request.intent == .plan ? dates.final(28, in: range).lowerBound : nil
        latestOnly = request.intent == .lastRun
        days =
            switch request.intent {
            case .daily: range
            case .plan: dates.final(7, in: range)
            default: nil
            }
    }

}

struct AnalysisRecords: Sendable {

    /// Ordered by start then import ordinal, oldest first.
    let workouts: [HealthWorkout]
    let days: [HealthDay]

}

protocol AnalysisReading: Sendable {
    func analysisSnapshot() async throws -> AnalysisSnapshot?

    func records(for query: AnalysisQuery) async throws -> AnalysisRecords

    func isCurrent(_ revision: UUID) async -> Bool
}
