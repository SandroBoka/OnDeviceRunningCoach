import XCTest
@testable import PrivateRunningCoach

final class HealthHistoryViewModelTests: XCTestCase {

    @MainActor func testDateSelectionResetsPagingAndOpensTheDaysWorkouts() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "SyntheticHealth", withExtension: "xml"))
        let repository = HealthRepository(root: root)
        let report = try await repository.replace(from: source, period: .six)
        let health = HealthViewModel(repository: repository)
        let daily = health.dailyList(for: report)

        await daily.load()
        let latest = try XCTUnwrap(daily.page.rows.first)
        let linked = daily.workouts(on: latest)
        await linked.load()
        XCTAssertEqual(linked.page.rows.count, latest.workoutCount)
        XCTAssertEqual(linked.page.rows.first?.sport, "Running")

        daily.page.older()
        await daily.load()
        XCTAssertEqual(daily.page.offset, repository.pageSize)
        XCTAssertTrue(daily.page.hasNewer)
        daily.through = HealthTime.noon(report.firstDay)
        await daily.load()
        XCTAssertEqual(daily.page.offset, 0)
        XCTAssertEqual(daily.page.total, 1)
        XCTAssertEqual(daily.page.rows.map(\.date), [report.firstDay])
        XCTAssertFalse(daily.page.hasOlder)
        daily.showLatest()
        await daily.load()
        XCTAssertFalse(daily.hasDateFilter)
        XCTAssertEqual(daily.page.rows.first, latest)
        XCTAssertEqual(daily.page.total, report.days)
    }

    @MainActor func testSportFilterSwitchesBetweenResultsAndAnEmptyList() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "SyntheticHealth", withExtension: "zip"))
        let repository = HealthRepository(root: root)
        let report = try await repository.replace(from: source, period: .six)
        let workouts = HealthViewModel(repository: repository).workoutList(for: report)
        XCTAssertEqual(workouts.sports, ["Running"])
        workouts.sport = "Cycling"
        await workouts.load()
        XCTAssertEqual(workouts.page.total, 0)
        XCTAssertTrue(workouts.page.rows.isEmpty)
        workouts.sport = "Running"
        await workouts.load()
        XCTAssertEqual(workouts.page.total, report.runs)
        XCTAssertEqual(workouts.page.rows.map(\.sport), ["Running"])
        workouts.sport = nil
        XCTAssertEqual(workouts.page.total, report.workoutCount)
    }

    @MainActor func testPageIgnoresOutdatedResultsAndRecoversAfterAnError() async {
        let page = HistoryPage<Int>(total: 5, size: 2)
        await page.load { _ in
            page.reset(total: 3)
            return [1, 2]
        }
        XCTAssertTrue(page.rows.isEmpty)
        XCTAssertFalse(page.loading)
        page.older()
        page.older()
        XCTAssertEqual(page.rangeDescription, "3–3 of 3")
        await page.load { _ in throw HealthFailure.storage }
        XCTAssertTrue(page.failed)
        await page.load { offset in [offset] }
        XCTAssertFalse(page.failed)
        XCTAssertEqual(page.rows, [2])
        page.newer()
        page.newer()
        XCTAssertEqual(page.offset, 0)
    }

}
