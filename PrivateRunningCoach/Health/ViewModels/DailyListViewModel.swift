import Foundation
import Observation

@MainActor @Observable
final class DailyListViewModel {

    private let reader: any HealthSummaryReading
    private let report: HealthReport
    private var selectedDate: Date?
    let page: HistoryPage<HealthDay>

    init(report: HealthReport, reader: any HealthSummaryReading) {
        self.report = report
        self.reader = reader
        page = HistoryPage(total: report.days, size: reader.pageSize)
    }

    var dateRange: ClosedRange<Date> { report.firstDay...report.lastDay }
    var hasDateFilter: Bool { selectedDate != nil }

    var through: Date {
        get { selectedDate ?? report.lastDay }
        set {
            let day = HealthTime.day(newValue)

            guard dateRange.contains(day), day != selectedDate else { return }

            selectedDate = day
            let days = HealthTime.calendar.dateComponents([.day], from: report.firstDay, to: day)
            page.reset(total: (days.day ?? 0) + 1)
        }
    }

    func showLatest() {
        selectedDate = nil
        page.reset(total: report.days)
    }

    func load() async {
        await page.load { offset in
            try await reader.days(through: selectedDate, offset: offset)
        }
    }

    func workouts(on day: HealthDay) -> WorkoutListViewModel {
        WorkoutListViewModel(report: report, reader: reader, day: day)
    }

}
