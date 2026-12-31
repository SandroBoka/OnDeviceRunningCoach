#if DEBUG
import Foundation

/// Read-only in-memory summaries. This source has no persistence or import interface.
struct SyntheticAnalysis: AnalysisReading {

    let snapshot: AnalysisSnapshot
    let workouts: [HealthWorkout]
    let days: [HealthDay]

    static let example: Self = {
        let start = HealthTime.calendar.date(from: DateComponents(year: 2026, month: 3, day: 1))!
        let rows: [(Double, Double, Double, Double)] = [
            (5, 1950, 150, 5.5), (4.5, 1782, 151, 6), (5.25, 2016, 154, 6.25),
            (4.75, 1795.5, 158, 6.5), (5, 1860, 156, 7), (5.5, 2013, 159, 7.5), (5, 1800, 160, 8),
        ]
        let runs = rows.enumerated()
            .map { index, row in
                let day = HealthTime.advance(start, days: index)
                let date = HealthTime.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)!
                return HealthWorkout(
                    id: index, sport: "Running", start: date, end: date.addingTimeInterval(row.1),
                    active: row.1, distance: row.0, averageHR: row.2, indoor: false, priorSleep: row.3)
            }
        let snapshot = AnalysisSnapshot(
            revision: UUID(), firstDay: start, lastDay: HealthTime.advance(start, days: 6),
            timeZone: HealthTime.zone.identifier, sports: ["Running"])
        // The example supplies preceding sleep only. Daily sleep is a separate measurement.
        let days = runs.map { HealthDay(date: HealthTime.day($0.start), workoutCount: 1) }
        return Self(snapshot: snapshot, workouts: runs, days: days)
    }()

    func analysisSnapshot() async throws -> AnalysisSnapshot? { snapshot }

    func isCurrent(_ revision: UUID) async -> Bool { revision == snapshot.revision }

    func records(for query: AnalysisQuery) async throws -> AnalysisRecords {

        guard query.revision == snapshot.revision else { throw AnalysisError.staleSnapshot }

        let matches =
            workouts.filter { row in
                query.workouts?.contains(row.start) == true
                    && (query.sport == nil || query.sport == row.sport
                        || row.start >= (query.allSportsFrom ?? .distantFuture))
            }
            .sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        return AnalysisRecords(
            workouts: try query.selectWorkouts(newestFirst: matches.reversed()) { $0 },
            days: days.filter { query.days?.contains($0.date) == true }.sorted { $0.date < $1.date })
    }

}
#endif
