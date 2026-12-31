import XCTest

@testable import PrivateRunningCoach

final class AnalysisTests: XCTestCase {

    private let example = SyntheticAnalysis.example

    private func run(
        _ request: AnalysisRequest, workouts: [HealthWorkout]? = nil, days: [HealthDay]? = nil,
        length: Int = 7
    ) async throws -> AnalysisResult {
        let rows = workouts ?? example.workouts
        let snapshot = AnalysisSnapshot(
            revision: UUID(), firstDay: HealthTime.advance(example.snapshot.lastDay, days: 1 - length),
            lastDay: example.snapshot.lastDay, timeZone: example.snapshot.timeZone,
            sports: Set(rows.map(\.sport)))
        let source = SyntheticAnalysis(snapshot: snapshot, workouts: rows, days: days ?? example.days)
        return try await AnalysisService(reader: source).analyze(request)
    }

    private func workout(
        _ day: Int, km: Double? = 5, seconds: Double? = 1800, sport: String = "Running",
        indoor: Bool? = false, overlap: Bool = false, hour: Int = 9, sleep: Double? = 6
    ) -> HealthWorkout {
        let date = HealthTime.advance(example.snapshot.firstDay, days: day - 1)
        let start = HealthTime.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date)!
        return HealthWorkout(
            id: day * 24 + hour, sport: sport, start: start, end: start.addingTimeInterval(3600),
            active: seconds, distance: km, averageHR: 150, indoor: indoor, priorSleep: sleep, overlap: overlap
        )
    }

    func testExampleStatsAndLatest() async throws {
        let stats = try await run(AnalysisRequest(.runStats, aggregation: .mean))
        let group = try XCTUnwrap(stats.groups.first)
        XCTAssertEqual(group.recorded, 7)
        XCTAssertEqual(group.eligible, 7)
        XCTAssertEqual(group.fact(.distance, .total)?.value, 35)
        let pace = try XCTUnwrap(group.fact(.pace, .weightedPace)?.value)
        XCTAssertEqual(pace, 377.61, accuracy: 0.005)
        XCTAssertEqual(HealthFormatter.pace(pace), "6:18/km")
        XCTAssertEqual(group.fact(.meanHR, .median)?.value, 156)
        XCTAssertEqual(group.fact(.meanHR, .mean)?.value, 1088.0 / 7)
        XCTAssertEqual(group.fact(.distance, .longest)?.date, "2026-03-06")
        XCTAssertEqual(group.fact(.distance, .longest)?.value, 5.5)
        XCTAssertEqual(group.fact(.pace, .fastest)?.date, "2026-03-07")

        let latest = try await run(AnalysisRequest(.lastRun))
        let last = try XCTUnwrap(latest.groups.first)
        XCTAssertEqual(last.date, "2026-03-07")
        XCTAssertEqual(last.indoor, .outdoor)
        XCTAssertEqual(last.fact(.active)?.value, 1800)
        XCTAssertEqual(last.fact(.elapsed)?.value, 1800)
        XCTAssertEqual(last.fact(.priorSleep)?.value, 8)
        XCTAssertEqual(HealthFormatter.pace(last.fact(.pace)?.value), "6:00/km")
        XCTAssertNil(last.fact(.maxHR)?.value)
        XCTAssertNotNil(last.fact(.power)?.unavailable)
    }

    func testExampleReferenceAndRoundedDeltas() async throws {
        let result = try await run(AnalysisRequest(.compareRun))
        XCTAssertEqual(result.status, .available)
        XCTAssertEqual(result.evidence.compactMap(\.date), (2...6).reversed().map { "2026-03-0\($0)" })
        let reference = try XCTUnwrap(result.groups.first { $0.role == .reference })
        XCTAssertEqual(reference.recorded, 5)
        XCTAssertEqual(reference.fact(.distance)?.value, 25)
        XCTAssertEqual(reference.fact(.pace)?.observed, 5)
        let pace = try XCTUnwrap(reference.fact(.pace)?.value)
        XCTAssertEqual(pace, 378.66, accuracy: 0.001)
        XCTAssertEqual(HealthFormatter.pace(pace), "6:19/km")
        XCTAssertEqual(reference.fact(.meanHR)?.value, 156)
        let delta = try XCTUnwrap(result.groups.last)
        XCTAssertEqual(delta.fact(.pace)?.value, -19)
        XCTAssertEqual(delta.fact(.pace)?.direction, .faster)
        XCTAssertEqual(delta.fact(.meanHR)?.value, 4)
        XCTAssertNil(delta.fact(.power)?.value)
        XCTAssertEqual(reference.fact(.power)?.observed, 0)
    }

    func testExampleSleepMediansAndMinimumCoverage() async throws {
        var rows = example.workouts
        for index in 0...4 { rows[index].power = 200 }
        let result = try await run(AnalysisRequest(.sleepVsRun), workouts: rows)
        let cohort = try XCTUnwrap(result.groups.first)
        XCTAssertEqual(cohort.eligible, 7)
        XCTAssertEqual(cohort.comparableDays, 7)
        XCTAssertEqual(cohort.fact(.priorSleep, .split)?.value, 6.5)
        let lower = try XCTUnwrap(result.groups.first { $0.role == .below })
        let upper = try XCTUnwrap(result.groups.first { $0.role == .atOrAbove })
        XCTAssertEqual(lower.recorded, 3)
        XCTAssertEqual(upper.recorded, 4)
        XCTAssertEqual(lower.fact(.priorSleep)?.value, 6)
        XCTAssertEqual(upper.fact(.priorSleep)?.value, 7.25)
        XCTAssertEqual(lower.fact(.pace)?.value, 390)
        XCTAssertEqual(upper.fact(.pace)?.value, 369)
        XCTAssertEqual(lower.fact(.meanHR)?.value, 151)
        XCTAssertEqual(upper.fact(.meanHR)?.value, 158.5)
        XCTAssertEqual(result.groups.last?.fact(.pace)?.value, -21)
        XCTAssertEqual(upper.fact(.power)?.observed, 2)
        XCTAssertNil(lower.fact(.power)?.value)
        XCTAssertNil(result.groups.last?.fact(.power))
    }

    func testExampleFiveKAndTrend() async throws {
        let five = try await run(AnalysisRequest(.fiveK))
        XCTAssertEqual(five.groups.first?.eligible, 3)
        XCTAssertEqual(five.evidence.compactMap(\.date), ["2026-03-07", "2026-03-05", "2026-03-01"])
        XCTAssertEqual(five.groups.last?.date, "2026-03-07")
        let trend = try await run(AnalysisRequest(.runTrend))
        XCTAssertEqual(trend.evidence.count, 1)
        XCTAssertEqual(trend.groups.first?.period?.first, "2026-03-01")
        XCTAssertEqual(trend.groups.first?.period?.last, "2026-03-03")
        XCTAssertEqual(trend.groups[1].period?.first, "2026-03-05")
        XCTAssertEqual(trend.groups[1].period?.last, "2026-03-07")
        XCTAssertEqual(trend.groups.last?.fact(.pace)?.direction, .faster)
    }

    func testIncompleteLatestAndIndependentTimedSubset() async throws {
        let rows = [
            workout(1, km: 4, seconds: 1600), workout(2, km: 5, seconds: nil),
            workout(3, km: 9, overlap: true), workout(4, km: 1, seconds: 0), workout(5, km: nil),
        ]
        let stats = try await run(AnalysisRequest(.runStats), workouts: rows)
        let group = try XCTUnwrap(stats.groups.first)
        XCTAssertEqual(group.recorded, 5)
        XCTAssertEqual(group.excluded, 1)
        XCTAssertEqual(group.fact(.distance, .subtotal)?.value, 10)
        XCTAssertEqual(group.fact(.pace)?.value, 400)
        XCTAssertEqual(group.fact(.pace)?.observed, 1)
        XCTAssertEqual(group.fact(.meanHR)?.observed, 4)
        let last = try await run(AnalysisRequest(.lastRun), workouts: rows)
        XCTAssertEqual(last.groups.first?.date, "2026-03-05")
        XCTAssertNil(last.groups.first?.fact(.pace)?.value)
        let compare = try await run(AnalysisRequest(.compareRun), workouts: rows)
        XCTAssertEqual(compare.status, .unavailable)
        let empty = try await run(AnalysisRequest(.lastRun, history: .rolling(2, .days)), workouts: rows)
        XCTAssertEqual(empty.status, .unavailable)
        XCTAssertTrue(empty.groups.isEmpty)
    }

    func testEnvironmentLabelsCannotChangeSelectionOrFacts() async throws {
        let dates = try AnalysisDates(example.snapshot, history: .whole)
        let range = try XCTUnwrap(dates.actual)
        let query = AnalysisQuery(
            request: AnalysisRequest(.compareRun), revision: example.snapshot.revision, dates: dates,
            range: range)
        let calculation = AnalysisCalculation(
            request: AnalysisRequest(.sleepVsRun), dates: dates, range: range)
        for labels: [Bool?] in [[nil, true, false], [true, nil, false], [false, nil, true]] {
            var mixed = example.workouts
            for index in mixed.indices { mixed[index].indoor = labels[index % 3] }
            let selected = try query.selectWorkouts(newestFirst: mixed.reversed()) { $0 }
            XCTAssertEqual(selected.map(\.id), Array(1...6))
            let cohort = try calculation.comparableDays(mixed)
            XCTAssertEqual(cohort.map(\.id), Array(0...6))
            for intent in [AnalysisIntent.compareRun, .sleepVsRun] {
                let expected = try await run(AnalysisRequest(intent))
                let pooled = try await run(AnalysisRequest(intent), workouts: mixed)
                XCTAssertEqual(pooled.status, .available)
                XCTAssertEqual(try pooled.factsJSON(), try expected.factsJSON())
            }
        }
    }

    func testInclusiveBoundariesPooledEnvironmentsAndTiedStarts() async throws {
        var target = workout(7, indoor: nil)
        target.id += 1
        target.power = 220
        var rows = [
            workout(1, km: 4.25, indoor: nil), workout(2, km: 5.75, seconds: nil, indoor: nil),
            workout(3, km: 4.249, indoor: nil), workout(4, km: 5.751, indoor: nil),
            workout(5, indoor: true), workout(6, indoor: false), workout(6, indoor: nil, overlap: true),
            target, workout(7, indoor: nil),
        ]
        rows[0].power = 180
        let result = try await run(AnalysisRequest(.compareRun), workouts: rows)
        XCTAssertEqual(
            result.evidence.compactMap(\.date), ["2026-03-06", "2026-03-05", "2026-03-02", "2026-03-01"])
        XCTAssertEqual(result.groups[1].fact(.pace)?.observed, 3)
        XCTAssertEqual(result.groups[1].fact(.power)?.observed, 1)
        XCTAssertEqual(result.groups.last?.fact(.power)?.value, 40)
        let single = try await run(AnalysisRequest(.compareRun), workouts: [rows[0], target])
        XCTAssertEqual(single.evidence.count, 1)
        let different = try await run(AnalysisRequest(.compareRun), workouts: [rows[4], target])
        XCTAssertEqual(different.status, .available)
        let five = try await run(
            AnalysisRequest(.fiveK),
            workouts: [
                workout(1, km: 4.9), workout(2, km: 5.1), workout(3, km: 4.899), workout(4, km: 5.101),
                workout(5, overlap: true), workout(6, seconds: nil), workout(7, km: 10),
            ])
        XCTAssertEqual(five.groups.first?.eligible, 2)
    }

    func testSameDayEarliestAndEqualSleepInsufficient() async throws {
        let rows = [
            workout(1, km: 5, hour: 12, sleep: 9), workout(1), workout(2), workout(3, sleep: nil),
            workout(4, overlap: true), workout(5, km: 10), workout(6, km: 10),
        ]
        let result = try await run(AnalysisRequest(.sleepVsRun), workouts: rows)
        XCTAssertEqual(result.status, .insufficient)
        XCTAssertEqual(result.groups.first?.recorded, 7)
        XCTAssertEqual(result.groups.first?.eligible, 5)
        XCTAssertEqual(result.groups.first?.comparableDays, 2)
        XCTAssertEqual(result.evidence.first?.date, "2026-03-01")
        XCTAssertEqual(result.evidence.first?.fact(.priorSleep)?.value, 6)
        XCTAssertEqual(result.groups[1].recorded, 0)
        XCTAssertEqual(result.groups[2].recorded, 2)
        XCTAssertFalse(result.groups.contains { $0.role == .difference })
        let one = try await run(AnalysisRequest(.sleepVsRun), workouts: [workout(1)])
        XCTAssertEqual(one.status, .insufficient)
    }

    func testDailyMissingMeasuredZeroAndLatest() async throws {
        var days = example.days
        days[0].values = [.steps: 0, .hrv: 50, .sleep: 6]
        days[1].values = [.steps: 200, .sleep: 8, .heartRate: 90]
        days[1].maximumHR = 150
        days[3].values = [.steps: 100, .resting: 60, .oxygen: 48]
        let result = try await run(AnalysisRequest(.daily), days: days)
        let steps = try XCTUnwrap(result.groups.first { $0.fact(.steps) != nil })
        XCTAssertEqual(steps.recorded, 7)
        XCTAssertEqual(steps.eligible, 3)
        XCTAssertEqual(steps.fact(.steps, .latest)?.date, "2026-03-04")
        XCTAssertEqual(steps.fact(.steps, .minimum)?.value, 0)
        XCTAssertEqual(steps.fact(.steps, .mean)?.value, 100)
        XCTAssertEqual(steps.fact(.steps, .subtotal)?.value, 300)
        let facts = result.groups.flatMap(\.facts)
        XCTAssertEqual(facts.first { $0.metric == .sleep && $0.operation == .median }?.value, 7)
        XCTAssertEqual(facts.first { $0.metric == .dailyMaxHR }?.value, 150)
        XCTAssertEqual(facts.first { $0.metric == .hrvSDNN }?.unit, "ms")
        XCTAssertFalse(facts.contains { $0.metric == .restingHR && $0.operation == .subtotal })
        XCTAssertNil(facts.first { $0.metric == .activeEnergy }?.value)
        let empty = try await run(AnalysisRequest(.daily, metrics: [.sleep]))
        XCTAssertEqual(empty.status, .unavailable)
    }

    func testMixedSportsAndPlanningHorizon() async throws {
        let rows = [
            workout(-39), workout(-33, sport: "Cycling"), workout(1), workout(2, km: 20, sport: "Cycling"),
            workout(5, km: nil, sport: "FunctionalStrengthTraining"),
        ]
        let all = try await run(AnalysisRequest(.activity), workouts: rows)
        XCTAssertEqual(all.groups.first?.recorded, 3)
        XCTAssertEqual(all.groups.last?.sport, "FunctionalStrengthTraining")
        XCTAssertEqual(all.evidence.count, 3)
        let cycling = try await run(AnalysisRequest(.activity, sport: "Cycling"), workouts: rows)
        XCTAssertEqual(cycling.groups.first?.recorded, 1)
        XCTAssertEqual(cycling.evidence.first?.fact(.distance)?.value, 20)
        let request = AnalysisRequest(.plan, history: .rolling(45, .days), planDays: 14)
        var days = example.days
        days[0].values[.sleep] = 8
        let plan = try await run(request, workouts: rows, days: days, length: 60)
        XCTAssertEqual(plan.planDays, 14)
        XCTAssertEqual(plan.coverage?.actual?.days, 45)
        XCTAssertEqual(plan.groups.first?.recorded, 1)
        XCTAssertEqual(plan.groups.first { $0.role == .recentSleep }?.eligible, 1)
        XCTAssertEqual(plan.groups.first { $0.role == .last28 }?.period?.days, 28)
        XCTAssertEqual(plan.evidence.first { $0.sport == "Cycling" }?.recorded, 1)
        let short = try await run(request)
        XCTAssertEqual(short.groups.first { $0.role == .last28 }?.period?.partial, true)
        XCTAssertNil(short.groups.first { $0.role == .recentSleep }?.fact(.sleep)?.value)
    }

    func testFilteredDeterministicPreviewIsBoundedAndKeepsSparseBuckets() async throws {
        let request = AnalysisRequest(.runTrend, metrics: [.pace], aggregation: .rollingWeeks)
        let result = try await run(request, length: 100)
        XCTAssertEqual(result.status, .insufficient)
        XCTAssertEqual(result.evidence.count, 15)
        XCTAssertEqual(result.evidence.first?.period?.partial, true)
        XCTAssertEqual(result.evidence.first?.recorded, 0)
        XCTAssertNil(result.evidence.first?.fact(.pace)?.value)
        let json = try result.factsJSON()
        let repeatRun = try await run(request, length: 100)
        XCTAssertEqual(json, try repeatRun.factsJSON())
        let preview = try JSONDecoder().decode(AnalysisResult.self, from: json)
        XCTAssertEqual(preview.schemaVersion, 1)
        XCTAssertEqual(preview.evidence.count, 8)
        XCTAssertEqual(preview.totalEvidence, 15)
        XCTAssertEqual(preview.omittedEvidence, 7)
        XCTAssertEqual(preview.coverage, result.coverage)
        let only = try await run(AnalysisRequest(.lastRun, metrics: [.pace]))
        let text = String(decoding: try only.factsJSON(), as: UTF8.self)
        for key in ["meanHR", "Sleep", "power", "indoor", "revision", "\"id\"", "source", "device"] {
            XCTAssertFalse(text.contains(key))
        }
        XCTAssertEqual(only.groups.first?.facts.count, 1)
    }

}
