import XCTest
@testable import PrivateRunningCoach

final class HealthCalculationTests: XCTestCase {

    private func date(_ timestamp: String) throws -> Date {
        var parser = AppleTimestamp()
        return try XCTUnwrap(parser.parse(timestamp))
    }

    private func scratch() throws -> SampleStore {
        let path = URL.temporaryDirectory.appending(component: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: path) }
        return try SampleStore(at: path)
    }

    func testZagrebCalendarBoundariesAndMonthEndClamp() throws {
        let export = try date("2026-12-30 17:00:00 +0100")
        let earliest = try date("2024-01-05T07:11:12Z")
        let cases: [(HealthPeriod, String)] = [
            (.three, "2026-09-30 00:00:00 +0200"),
            (.six, "2026-06-30 00:00:00 +0200"),
            (.twelve, "2025-12-30 00:00:00 +0100"),
            (.all, "2024-01-05 00:00:00 +0100"),
        ]
        for (period, start) in cases {
            let window = try HealthTime.window(export: export, period: period, earliest: earliest)
            XCTAssertEqual(window.lowerBound, try date(start))
            XCTAssertEqual(window.upperBound, try date("2026-12-30 00:00:00 +0100"))
            XCTAssertFalse(window.contains(window.upperBound))
            XCTAssertTrue(window.contains(window.lowerBound))
            if period == .six {
                XCTAssertEqual(HealthTime.advance(window.lowerBound, days: 183), window.upperBound)
                XCTAssertEqual(
                    HealthTime.advance(window.upperBound, days: -1), try date("2026-12-29 00:00:00 +0100"))
            }
        }
        let clamped = try HealthTime.window(
            export: date("2024-05-31T12:00:00Z"), period: .three, earliest: nil)
        XCTAssertEqual(clamped.lowerBound, try date("2024-02-29 00:00:00 +0100"))
        XCTAssertThrowsError(try HealthTime.window(export: export, period: .all, earliest: nil))
    }

    func testOffsetEquivalenceAndInvalidTimestamps() throws {
        XCTAssertEqual(try date("2026-12-29 18:30:00.500 -0500"), try date("2026-12-30T00:30:00.5+01:00"))
        XCTAssertEqual(
            HealthTime.day(try date("2026-12-29T23:30:00Z")), try date("2026-12-30 00:00:00 +0100"))
        var parser = AppleTimestamp()
        for value in [
            "2026-02-29 00:00:00 +0100", "2026-01-01 12:00:00", "2026-01-01 12:00:00 +1460",
            "2026-12-25T24:00:00Z",
        ] {
            XCTAssertNil(parser.parse(value))
        }
    }

    func testSleepUsesElapsedSecondsAtBothDSTChanges() throws {
        let store = try scratch()
        let spring = try date("2026-03-29 00:00:00 +0100")
        let autumn = try date("2026-10-25 00:00:00 +0200")
        for day in [spring, autumn] {
            let start = HealthTime.advance(day, days: -1)
            _ = try store.add(
                metric: .sleep, day: start, source: 1, start: start, end: HealthTime.advance(day, days: 1),
                value: 0)
        }
        try store.mergeSleep()
        XCTAssertEqual(try store.sleepHours(day: spring), 23)
        XCTAssertEqual(try store.sleepHours(day: autumn), 25)
        XCTAssertNil(try store.sleepHours(day: HealthTime.advance(spring, days: 5)))
    }

    func testUnitsZeroNonFiniteAndPaceCarry() throws {
        var quality = HealthQuality()

        func converted(_ unit: HealthUnit, _ number: String, _ label: String) -> Double? {
            unit.convert(number, label, quality: &quality)
        }

        XCTAssertEqual(converted(.duration, "0.5", "hr"), 1800)
        XCTAssertEqual(converted(.duration, "28", "min"), 1680)
        XCTAssertEqual(converted(.metric(.distance), "1", "mi"), 1.609344)
        XCTAssertEqual(converted(.metric(.distance), "750", "m"), 0.75)
        XCTAssertEqual(converted(.metric(.hrv), "0.055", "s"), 55)
        XCTAssertEqual(converted(.metric(.heartRate), "2", "count/s"), 120)
        XCTAssertEqual(converted(.metric(.power), "0.24", "kW"), 240)
        XCTAssertEqual(converted(.metric(.speed), "1", "mph"), 1.609344)
        XCTAssertEqual(try XCTUnwrap(converted(.metric(.energy), "4.184", "kJ")), 1, accuracy: 0.0001)
        for label in ["mL/kg*min", "mL/kg/min", "mL/(kg·min)", "ml·kg⁻¹·min⁻¹"] {
            XCTAssertEqual(converted(.metric(.oxygen), "43", label), 43)
        }
        XCTAssertNil(converted(.metric(.oxygen), "2000", "mL/min"))
        XCTAssertEqual(quality.oxygenUnsupported, 1)
        for text in ["NaN", "inf", "-5", "0", ""] {
            XCTAssertNil(converted(.metric(.oxygen), text, "mL/kg/min"))
        }
        XCTAssertEqual(quality.oxygenInvalid, 5)
        XCTAssertEqual(HealthUnit.metric(.steps).convert("0", "count", quality: &quality, allowZero: true), 0)
        XCTAssertEqual(HealthFormatter.pace(359.6), "6:00/km")
        XCTAssertEqual(HealthFormatter.pace(nil), "—")
    }

    func testSourceTiesUseFirstEncounterPerMetricAndDay() throws {
        let store = try scratch()
        let day = try date("2026-06-30 00:00:00 +0200")

        func add(_ metric: HealthMetric, _ source: Int, _ values: [Double]) throws {
            for (index, value) in values.enumerated() {
                let instant = day.addingTimeInterval(Double(index))
                _ = try store.add(
                    metric: metric, day: day, source: source, start: instant, end: instant, value: value)
            }
        }

        try add(.steps, 2, [0])
        try add(.steps, 1, [999])
        try add(.resting, 1, [70, 40, 52])
        try add(.hrv, 1, [40, 20, 50, 30])
        try add(.power, 1, [210, 230])
        try add(.energy, 1, [12, 15])
        try add(.distance, 1, [1.5, 2])
        try add(.speed, 1, [8, 12])
        try store.mergeSleep()
        let daily = try store.daily(day)
        XCTAssertEqual(daily.multipleSources, [.steps])
        XCTAssertEqual(daily.values[.steps], 0)
        XCTAssertEqual(daily.values[.resting], 52)
        XCTAssertEqual(daily.values[.hrv], 35)
        XCTAssertEqual(daily.values[.power], 220)
        XCTAssertEqual(daily.values[.energy], 27)
        XCTAssertEqual(daily.values[.distance], 3.5)
        XCTAssertEqual(daily.values[.speed], 10)
        XCTAssertNil(daily.maximumHR)
    }

    func testDuplicatesOverlapsAdjacentEndpointsAndWeightedPace() throws {
        let day = try date("2026-06-30 00:00:00 +0200")
        let stop = HealthTime.advance(day, days: 1)

        func draft(_ id: Int, _ start: Double, _ end: Double, _ km: Double?, _ sport: String = "Running")
            -> WorkoutDraft
        {
            let workout = HealthWorkout(
                id: id, sport: sport, start: day.addingTimeInterval(start),
                end: day.addingTimeInterval(end), active: end - start, distance: km)
            return WorkoutDraft(summary: workout, source: nil)
        }

        let drafts = [
            draft(1, 0, 600, nil), draft(2, 0, 600, 2), draft(3, 0, 600, 3),
            draft(4, 100, 200, 1), draft(5, 600, 900, 1), draft(6, 900, 2100, 3),
            draft(7, 900, 2100, 4, "Cycling"), draft(8, 2200, 2400, nil),
        ]
        let parsed = ParsedHealth(
            export: stop, period: .all, window: day..<stop, workouts: drafts, quality: HealthQuality())
        let result = try HealthAggregation.summarize(
            parsed, samples: scratch(), progress: HealthProgressReporter { _ in })
        XCTAssertEqual(result.workouts.map(\.id), [2, 4, 5, 6, 7, 8])
        XCTAssertEqual(result.workouts.filter(\.overlap).map(\.id), [2, 4])
        XCTAssertEqual(result.report.quality.duplicateWorkouts, 2)
        XCTAssertEqual(result.report.quality.overlaps, 2)
        XCTAssertEqual(result.report.runsWithDistance, 2)
        XCTAssertEqual(result.report.timedRuns, 2)
        XCTAssertNil(result.report.runningDistance)
        XCTAssertEqual(result.report.runningPace, 375)
    }

}
