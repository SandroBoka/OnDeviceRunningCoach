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

    enum Selection: Sendable { case all, latest, comparison }

    let revision: UUID
    let workouts: Range<Date>?
    let sport: String?
    let allSportsFrom: Date?
    let selection: Selection
    let days: Range<Date>?

    init(
        request: AnalysisRequest, revision: UUID, dates: AnalysisDates, range: Range<Date>
    ) {
        self.revision = revision
        workouts = request.intent == .daily ? nil : range
        sport = request.intent == .activity ? request.sport : "Running"
        allSportsFrom = request.intent == .plan ? dates.final(28, in: range).lowerBound : nil
        selection =
            switch request.intent {
            case .lastRun: .latest
            case .activity where request.selection == .latestActivity: .latest
            case .compareRun: .comparison
            default: .all
            }
        days =
            switch request.intent {
            case .daily: range
            case .plan: dates.final(7, in: range)
            default: nil
            }
    }

    /// Distance and overlap live in the payload. Decode newest first and stop as soon
    /// as the requested event or baseline is complete. Both readers use this same selection.
    func selectWorkouts<Rows: Sequence>(
        newestFirst rows: Rows, decode: (Rows.Element) throws -> HealthWorkout
    ) throws -> [HealthWorkout] {
        var selected: [HealthWorkout] = []
        for row in rows {
            try Task.checkCancellation()
            let run = try decode(row)

            if selection == .comparison, let target = selected.first {

                guard run.start < target.start, !run.overlap,
                    let km = run.knownKM, target.comparableDistance?.contains(km) == true
                else { continue }

            }

            selected.append(run)

            if selection == .latest { break }

            if selection == .comparison, selected.count == 6 || run.comparableDistance == nil { break }

        }
        return selected.reversed()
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
