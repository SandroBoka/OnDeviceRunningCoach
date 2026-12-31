import XCTest
@testable import PrivateRunningCoach

final class HealthImportTests: XCTestCase {

    private let files = FileManager.default
    private let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    private var root: URL { folder.appending(component: "HealthSnapshots") }

    override func setUpWithError() throws {
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try files.removeItem(at: folder)
    }

    private func fixture(_ ext: String) throws -> URL {
        try XCTUnwrap(
            Bundle(for: HealthImportTests.self).url(forResource: "SyntheticHealth", withExtension: ext))
    }

    private func write(_ data: Data, ext: String = "xml") throws -> URL {
        let url = folder.appending(component: UUID().uuidString).appendingPathExtension(ext)
        try data.write(to: url)
        return url
    }

    private func xml(_ body: String, export: String = "2026-12-30 17:00:00 +0100") throws -> URL {
        try write(Data("<HealthData><ExportDate value=\"\(export)\"/>\(body)</HealthData>".utf8))
    }

    func testAppleDeclarationsZIPAndXMLProduceIdenticalSummaries() async throws {
        let repository = HealthRepository(root: root)
        let first = try await repository.replace(from: fixture("xml"), period: .six)
        let workouts = try await repository.workouts()
        let days = try await repository.days()
        XCTAssertEqual(first.days, 183)
        XCTAssertEqual(days.count, repository.pageSize)
        XCTAssertEqual(first.timeZone, "Europe/Zagreb")
        XCTAssertEqual(first.sports, ["Running": 1])
        XCTAssertEqual(first.runsWithHR, 1)
        XCTAssertEqual(first.runsWithSleep, 1)
        XCTAssertEqual(first.runsWithDistance, 1)
        XCTAssertEqual(first.runningDistance, 4.8)
        XCTAssertEqual(first.runningPace, 350)
        XCTAssertEqual(first.quality.oxygenProcessed, 2)
        XCTAssertEqual(first.quality.oxygenUnsupported, 1)
        XCTAssertEqual(first.quality.duplicateSamples, 1)
        XCTAssertEqual(first.quality.multipleSourceDays, 1)
        XCTAssertEqual(first.quality.coverage[.sleep], 1)
        let run = try XCTUnwrap(workouts.first)
        XCTAssertEqual(run.active, 1680)
        XCTAssertEqual(run.elapsed, 1800)
        XCTAssertEqual(run.distance, 4.8)
        XCTAssertEqual(HealthFormatter.pace(run.pace), "5:50/km")
        XCTAssertEqual(run.indoor, false)
        XCTAssertEqual(run.priorSleep, 6.5)
        XCTAssertEqual(run.averageHR, 130)
        XCTAssertEqual(run.maximumHR, 140)
        XCTAssertEqual(run.power, 220)
        XCTAssertEqual(try XCTUnwrap(run.speed), 10.8, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(run.energy), 100, accuracy: 0.001)
        XCTAssertEqual(run.derived, [.meanHR, .maxHR, .power])
        let day = try XCTUnwrap(days.first)
        XCTAssertEqual(day.workoutCount, 1)
        XCTAssertEqual(day.values[.steps], 30)
        XCTAssertEqual(day.values[.sleep], 7)
        XCTAssertEqual(day.values[.heartRate], 140)
        XCTAssertEqual(day.maximumHR, 160)
        XCTAssertEqual(day.values[.oxygen], 44)
        XCTAssertEqual(day.multipleSources, [.heartRate, .steps])
        XCTAssertTrue(days[1].values.isEmpty)

        let repeated = try await repository.replace(from: fixture("zip"), period: .six)
        let filtered = try await repository.workouts(sport: "Running", on: day.date)
        let reread = try await repository.days()
        let last = try await repository.days(offset: 150)
        XCTAssertEqual(last.count, 33)
        XCTAssertEqual(last.last?.date, first.firstDay)
        XCTAssertEqual(repeated.quality, first.quality)
        XCTAssertEqual(repeated.workoutCount, 1)
        XCTAssertEqual(filtered, workouts)
        XCTAssertEqual(reread, days)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path).count, 2)
    }

    func testRelaunchDiscardsAbandonedStagingAndDeletionLeavesOriginal() async throws {
        let source = try write(Data(contentsOf: fixture("zip")), ext: "zip")
        let first = try await HealthRepository(root: root).replace(from: source, period: .all)
        XCTAssertEqual(first.days, 2)
        let abandoned = root.appending(path: "\(UUID().uuidString)/staging")
        try files.createDirectory(at: abandoned, withIntermediateDirectories: true)
        let restored = HealthRepository(root: root)
        let report = try await restored.recover()
        XCTAssertEqual(report, first)
        XCTAssertFalse(files.fileExists(atPath: abandoned.path))
        let days = try await restored.days()
        XCTAssertEqual(days.first?.values[.sleep], 7)
        let remaining = try files.subpathsOfDirectory(atPath: root.path)
        XCTAssertFalse(
            remaining.contains {
                $0.contains("staging") || $0.hasSuffix(".xml") || $0.contains("observations")
            })
        try await restored.deleteAll()
        let after = try await HealthRepository(root: root).recover()
        XCTAssertNil(after)
        XCTAssertFalse(files.fileExists(atPath: root.path))
        XCTAssertTrue(files.fileExists(atPath: source.path))
    }

    private func expectFailure(_ failure: HealthFailure, from url: URL, in repository: HealthRepository)
        async throws
    {
        do {
            _ = try await repository.replace(from: url, period: .three)
            XCTFail("Unexpectedly accepted invalid input")
        } catch let error as HealthFailure {
            XCTAssertEqual(error, failure)
        }
    }

    func testFailedReplacementsLeavePublishedSnapshotAvailable() async throws {
        let repository = HealthRepository(root: root)
        let saved = try await repository.replace(from: fixture("zip"), period: .six)
        let inputs: [(HealthFailure, URL)] = [
            (.empty, try xml("")),
            (.empty, try write(Data())),
            (.unsupported, try write(Data("<ClinicalDocument/>".utf8))),
            (.unsupported, try write(Data([1, 2]), ext: "txt")),
            (.archive, try write(Data([1, 2]), ext: "zip")),
            (.malformed, try xml("<Record>")),
            (.exportDate, try write(Data("<HealthData/>".utf8))),
            (.exportDate, try xml("", export: "no date")),
            (.exportDate, try xml("<ExportDate value=\"2026-12-30T00:00:00Z\"/>")),
            (
                .unsafe,
                try write(Data(#"<!DOCTYPE HealthData [<!ENTITY x "x">]><HealthData>&x;</HealthData>"#.utf8))
            ),
            (
                .unsafe,
                try write(Data(#"<!DOCTYPE HealthData SYSTEM "file:///synthetic"><HealthData/>"#.utf8))
            ),
            (.limit, try xml(String(repeating: "<a>", count: 64) + String(repeating: "</a>", count: 64))),
            (.unavailable, folder.appending(component: "missing.xml")),
        ]
        for (error, url) in inputs {
            try await expectFailure(error, from: url, in: repository)
        }
        let restored = try await HealthRepository(root: root).recover()
        XCTAssertEqual(restored, saved)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path).count, 2)
    }

    func testCancellationBeforePublicationPreservesPreviousStore() async throws {
        let repository = HealthRepository(root: root)
        let source = try fixture("zip")
        let saved = try await repository.replace(from: source, period: .six)
        for stage: HealthProgress.Stage in [.extracting, .parsing, .workouts, .days, .saving] {
            let task = Task {
                try await repository.replace(from: source, period: .twelve) { progress in
                    if progress.stage == stage {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                }
            }
            do {
                _ = try await task.value
                XCTFail("Published a cancelled snapshot")
            } catch is CancellationError {}
            let active = try await repository.report()
            XCTAssertEqual(active, saved)
            XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path).count, 2)
        }
    }

    func testLocalizedFilenameUnsafePathAndBadChecksum() async throws {
        let repository = HealthRepository(root: root)
        let original = try Data(contentsOf: fixture("zip"))

        func renamed(_ name: String) throws -> URL {
            var bytes = original
            let needle = Data("export.xml".utf8)
            XCTAssertEqual(name.utf8.count, needle.count)
            while let range = bytes.range(of: needle) {
                bytes.replaceSubrange(range, with: name.utf8)
            }
            return try write(bytes, ext: "zip")
        }

        let imported = try await repository.replace(from: renamed("izvodi.xml"), period: .three)
        XCTAssertEqual(imported.runs, 1)
        try await expectFailure(.archive, from: renamed("../bad.xml"), in: repository)
        var corrupted = original
        let header = try XCTUnwrap(corrupted.range(of: Data([0x50, 0x4b, 0x01, 0x02]), options: .backwards))
        corrupted[header.lowerBound + 16] ^= 1
        try await expectFailure(.archive, from: write(corrupted, ext: "zip"), in: repository)
    }

    func testAmbiguousEncryptedAndSymlinkEntriesAreRejected() async throws {
        let repository = HealthRepository(root: root)
        let original = try Data(contentsOf: fixture("zip"))
        var ambiguous = original
        let metadata = Data("__MACOSX/._export.xml".utf8)
        let replacement = Data("folder0001/export.xml".utf8)
        XCTAssertEqual(metadata.count, replacement.count)
        while let range = ambiguous.range(of: metadata) {
            ambiguous.replaceSubrange(range, with: replacement)
        }
        try await expectFailure(.ambiguous, from: write(ambiguous, ext: "zip"), in: repository)

        // Change just the last central directory entry, leaving the XML intact.
        let signature = Data([0x50, 0x4b, 0x01, 0x02])
        let index = try XCTUnwrap(original.range(of: signature, options: .backwards)).lowerBound
        var encrypted = original
        encrypted[index + 8] |= 1
        try await expectFailure(.archive, from: write(encrypted, ext: "zip"), in: repository)
        var symlink = original
        symlink[index + 5] = 3  // Unix creator
        symlink[index + 41] = 0xa0  // S_IFLNK
        try await expectFailure(.archive, from: write(symlink, ext: "zip"), in: repository)
    }

    func testInvalidPointerDoesNotDiscardSnapshots() async throws {
        let repository = HealthRepository(root: root)
        _ = try await repository.replace(from: fixture("xml"), period: .six)
        let pointer = root.appending(component: "current")
        let valid = try Data(contentsOf: pointer)
        try Data("invalid".utf8).write(to: pointer)
        do {
            _ = try await HealthRepository(root: root).recover()
            XCTFail("Accepted invalid selection")
        } catch let error as HealthFailure {
            XCTAssertEqual(error, .storage)
        }
        try valid.write(to: pointer)
        let report = try await HealthRepository(root: root).recover()
        XCTAssertEqual(report?.days, 183)
    }

    func testPartialWorkoutsLateExportDateAndSleepBeforePeriod() async throws {
        let body = """
            <HealthData>
            <Record type="HKCategoryTypeIdentifierSleepAnalysis" value="HKCategoryValueSleepAnalysisAsleepDeep"
                startDate="2026-06-29 11:00:00 +0200" endDate="2026-06-30 05:00:00 +0200"/>
            <Record type="HKCategoryTypeIdentifierSleepAnalysis" value="HKCategoryValueSleepAnalysisAwake"
                startDate="2026-06-30 05:00:00 +0200" endDate="2026-06-30 06:00:00 +0200"/>
            <Workout workoutActivityType="HKWorkoutActivityTypeMoonWalking" startDate="2026-06-30 06:00:00 +0200"
                endDate="2026-06-30 06:05:00 +0200" duration="303" durationUnit="s"/>
            <Workout workoutActivityType="HKWorkoutActivityTypeRunning" startDate="2026-12-29 23:30:00 +0100"
                endDate="2026-12-30 00:00:00 +0100"/>
            <Record type="HKQuantityTypeIdentifierHeartRate" unit="bpm" value="140"
                startDate="2026-12-29 23:31:00 +0100"/>
            <Workout workoutActivityType="HKWorkoutActivityTypeRunning" startDate="2026-12-29 23:30:00 +0100"
                endDate="2026-12-30 00:00:01 +0100"/>
            <Workout workoutActivityType="HKWorkoutActivityTypeRunning" startDate="2026-12-29 23:30:00 +0100"
                endDate="2026-12-29 23:30:00 +0100"/>
            <ExportDate value="2026-12-30 17:00:00 +0100"/>
            </HealthData>
            """
        let repository = HealthRepository(root: root)
        let report = try await repository.replace(from: write(Data(body.utf8)), period: .six)
        let workouts = try await repository.workouts()
        let first = try await repository.days(through: report.firstDay)
        XCTAssertEqual(first.first?.values[.sleep], 17)
        XCTAssertEqual(report.quality.ignoredSleep, 1)
        XCTAssertEqual(report.quality.invalidWorkouts, 2)
        XCTAssertEqual(report.quality.invalidDurations, 1)
        XCTAssertEqual(workouts.map(\.sport), ["Running", "MoonWalking"])
        XCTAssertTrue(workouts.last?.invalidDuration == true)
        XCTAssertEqual(workouts.last?.priorSleep, 17)
        XCTAssertNil(workouts.last?.active)
        XCTAssertNil(workouts.first?.active)
        XCTAssertNil(workouts.first?.pace)
        XCTAssertNil(workouts.first?.averageHR)
        XCTAssertNil(workouts.first?.indoor)
        XCTAssertNil(report.runningDistance)
        XCTAssertNil(report.runningPace)
    }

    @MainActor func testHealthWithoutModelAndInterruptedReplacement() async throws {
        let model = HealthViewModel(repository: HealthRepository(root: root))
        model.restore()
        await model.task?.value
        XCTAssertNil(model.failure)
        XCTAssertEqual(model.period, .six)
        model.requestImport()
        XCTAssertTrue(model.pickingFile)
        model.picked(.success(try fixture("xml")))
        await model.task?.value
        let report = try XCTUnwrap(model.report)
        model.requestImport()
        XCTAssertEqual(model.confirmation, .replace)
        model.confirmed(.replace)
        model.picked(.success(try fixture("zip")))
        model.cancel(reason: .interrupted)
        await model.task?.value
        XCTAssertEqual(model.failure, .interrupted)
        XCTAssertEqual(report, model.report)
        XCTAssertFalse(model.busy)
        model.retry()
        XCTAssertEqual(model.confirmation, .replace)
        model.confirmed(.delete)
        await model.task?.value
        XCTAssertNil(model.report)
    }

    func testMultiBlockZIPAndCrossMidnightFallback() async throws {
        let url = try XCTUnwrap(
            Bundle(for: HealthImportTests.self).url(forResource: "SyntheticBlocks", withExtension: "zip"))
        let repository = HealthRepository(root: root)
        let report = try await repository.replace(from: url, period: .all)
        let workouts = try await repository.workouts()
        let days = try await repository.days()
        let run = try XCTUnwrap(workouts.first)
        XCTAssertEqual(report.days, 2)
        XCTAssertEqual(report.quality.duplicateSamples, 4_999)
        XCTAssertEqual(days.last?.values[.steps], 12)
        XCTAssertEqual(days.last?.workoutCount, 1)
        XCTAssertEqual(days.first?.workoutCount, 0)
        XCTAssertEqual(run.active, 602)
        XCTAssertEqual(run.elapsed, 600)
        XCTAssertEqual(run.indoor, true)
        XCTAssertEqual(run.averageHR, 132)
        XCTAssertEqual(run.maximumHR, 165)
        XCTAssertEqual(run.speed, 9)
        XCTAssertEqual(run.derived, [.maxHR, .speed])
    }

    func testFreeSpaceGuardAndDiskFullErrors() {
        XCTAssertThrowsError(try HealthFiles.checkSpace(folder, bytes: Int64.max / 2)) { error in
            XCTAssertEqual(error as? HealthFailure, .space)
        }
        XCTAssertEqual(HealthFailure.classify(CocoaError(.fileWriteOutOfSpace), fallback: .storage), .space)
    }

    func testStreamingOneHundredThousandDistinctSamples() async throws {
        let repository = HealthRepository(root: root)
        let url = try write(Data())
        let output = try FileHandle(forWritingTo: url)
        try output.write(contentsOf: Data(#"<HealthData><ExportDate value="2026-12-30T00:00:00Z"/>"#.utf8))
        let count = 100_000
        for offset in stride(from: 0, to: count, by: 500) {
            var batch = ""
            for i in offset..<(offset + 500) {
                batch +=
                    #"<Record type="HKQuantityTypeIdentifierStepCount" unit="count" value="\#(i)" startDate="2026-12-29T05:30:00Z"/>"#
            }
            try output.write(contentsOf: Data(batch.utf8))
        }
        try output.write(contentsOf: Data("</HealthData>".utf8))
        let bytes = try output.offset()
        try output.close()
        let start = ContinuousClock.now
        let report = try await repository.replace(from: url, period: .all)
        let elapsed = start.duration(to: .now)
        print("Synthetic streaming test \(count) records, \(bytes) bytes, \(elapsed) for import")
        let days = try await repository.days()
        XCTAssertEqual(report.quality.records, count)
        XCTAssertEqual(report.quality.duplicateSamples, 0)
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days.first?.values[.steps], Double(count * (count - 1) / 2))
    }

}
