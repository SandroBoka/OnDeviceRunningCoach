import XCTest

@testable import PrivateRunningCoach

final class AnalysisScopeTests: XCTestCase {

    private func date(_ month: Int, _ day: Int, year: Int = 2026) -> Date {
        HealthTime.calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func scope(_ history: AnalysisPeriod, ending: Date, first: Date? = nil) throws -> AnalysisDates {
        let snapshot = AnalysisSnapshot(
            revision: UUID(), firstDay: first ?? date(1, 1, year: 2023), lastDay: ending,
            timeZone: "Europe/Zagreb", sports: [])
        return try AnalysisDates(snapshot, history: history)
    }

    func testCalendarWeeksDSTLeapDayAndMonthEnd() throws {
        let end = date(3, 30)
        let rolling = try scope(.rolling(7, .days), ending: end)
        XCTAssertEqual(rolling.coverage.anchor, "2026-03-30")
        XCTAssertEqual(rolling.coverage.actual?.first, "2026-03-24")
        XCTAssertEqual(rolling.coverage.actual?.days, 7)
        XCTAssertEqual(
            rolling.requested.upperBound.timeIntervalSince(rolling.requested.lowerBound), 167 * 3600)
        let week = try scope(.previousWeek, ending: end).coverage.actual
        XCTAssertEqual(week?.first, "2026-03-23")
        XCTAssertEqual(week?.last, "2026-03-29")
        XCTAssertEqual(try scope(.thisWeek, ending: end).coverage.actual?.days, 1)
        XCTAssertEqual(try scope(.thisMonth, ending: end).coverage.actual?.days, 30)
        XCTAssertEqual(try scope(.previousMonth, ending: end).coverage.actual?.days, 28)
        XCTAssertEqual(try scope(.rolling(1, .months), ending: end).coverage.actual?.first, "2026-02-28")
        let leap = try scope(.rolling(2, .months), ending: date(3, 30, year: 2024))
        let months = try leap.bins(leap.requested, by: .rollingMonths)
        XCTAssertEqual(months.map { leap.iso($0.0.lowerBound) }, ["2024-01-31", "2024-02-29"])
        let autumn = try scope(.rolling(1, .weeks), ending: date(10, 25))
        XCTAssertEqual(autumn.requested.upperBound.timeIntervalSince(autumn.requested.lowerBound), 169 * 3600)
    }

    func testPartialEmptyAndStrictCustomWindows() throws {
        let end = date(3, 7)
        let start = date(3, 1)
        let partial = try scope(.rolling(28, .days), ending: end, first: start).coverage
        XCTAssertEqual(partial.requested.days, 28)
        XCTAssertEqual(partial.actual?.days, 7)
        XCTAssertEqual(partial.actual?.partial, true)
        XCTAssertNil(try scope(.previousMonth, ending: end, first: start).actual)
        XCTAssertThrowsError(try scope(.custom(end, start), ending: end))
        XCTAssertThrowsError(try scope(.custom(start, date(3, 8)), ending: end))
        XCTAssertThrowsError(try scope(.custom(date(2, 28), end), ending: end, first: start))
        XCTAssertEqual(try scope(.custom(end, end), ending: end).coverage.actual?.days, 1)
    }

    func testQueriesUsePublishedScopeAndRejectStaleRevisions() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "SyntheticHealth", withExtension: "xml"))
        let repository = HealthRepository(root: root)
        _ = try await repository.replace(from: source, period: .six)
        let metadata = try await repository.analysisSnapshot()
        let snapshot = try XCTUnwrap(metadata)
        let dates = try AnalysisDates(snapshot, history: .whole)
        let range = try XCTUnwrap(dates.actual)

        func query(_ request: AnalysisRequest) -> AnalysisQuery {
            AnalysisQuery(request: request, revision: snapshot.revision, dates: dates, range: range)
        }

        let plan = try await repository.records(for: query(AnalysisRequest(.plan, planDays: 14)))
        XCTAssertEqual(plan.days.count, 7)
        XCTAssertEqual(plan.workouts.count, 1)
        let latest = try await repository.records(for: query(AnalysisRequest(.lastRun)))
        XCTAssertTrue(latest.days.isEmpty)
        XCTAssertEqual(latest.workouts.first?.distance, 4.8)
        let cycling = try await repository.records(for: query(AnalysisRequest(.activity, sport: "Cycling")))
        XCTAssertTrue(cycling.workouts.isEmpty)
        let stale = query(AnalysisRequest(.daily))
        _ = try await repository.replace(from: source, period: .six)
        do {
            _ = try await repository.records(for: stale)
            XCTFail("Accepted an old revision")
        } catch AnalysisError.staleSnapshot {}
        try await repository.deleteAll()
        let active = try await repository.analysisSnapshot()
        XCTAssertNil(active)
    }

}
