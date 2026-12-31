import Foundation
import Observation

@MainActor @Observable
final class WorkoutListViewModel {

    private let reader: any HealthSummaryReading
    private let report: HealthReport
    let day: HealthDay?
    let sports: [String]
    let page: HistoryPage<HealthWorkout>

    var sport: String? {
        didSet {

            guard sport != oldValue else { return }

            let count = sport.map { report.sports[$0, default: 0] } ?? report.workoutCount
            page.reset(total: day?.workoutCount ?? count)
        }
    }

    init(report: HealthReport, reader: any HealthSummaryReading, day: HealthDay? = nil) {
        self.report = report
        self.reader = reader
        self.day = day
        sports = Set(report.sports.keys).union(["Running"]).sorted()
        page = HistoryPage(total: day?.workoutCount ?? report.workoutCount, size: reader.pageSize)
    }

    func load() async {
        await page.load { offset in
            try await reader.workouts(sport: sport, on: day?.date, offset: offset)
        }
    }

}
