import XCTest

@testable import PrivateRunningCoach

/// Deliberately finishes after cancellation to verify the view model rejects late values.
private actor DelayedAnalysis: Analyzing {

    private var resume: CheckedContinuation<Void, Never>?
    private let started: AsyncStream<Void>.Continuation

    init(started: AsyncStream<Void>.Continuation) {
        self.started = started
    }

    func analyze(_ request: AnalysisRequest) async throws -> AnalysisResult {
        await withCheckedContinuation { pending in
            resume = pending
            started.yield(())
        }
        return AnalysisResult(request)
    }

    func finish() {
        resume?.resume()
        resume = nil
    }

}

final class AnalysisPlaygroundTests: XCTestCase {

    private func fixture() throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SyntheticHealth", withExtension: "xml"))
    }

    @MainActor func testSourceIsExplicitAndChangesClearResults() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = HealthRepository(root: root)
        let model = HealthViewModel(repository: repository).playground
        XCTAssertFalse(model.hasSource)
        model.run()
        XCTAssertNil(model.task)
        model.select(.synthetic)
        model.select(.imported)
        XCTAssertEqual(model.source, .synthetic)
        for intent in AnalysisIntent.supported {
            model.settings.intent = intent
            XCTAssertNil(model.preview)
            model.run()
            await model.task?.value
            let preview = try XCTUnwrap(model.preview)
            XCTAssertEqual(preview.result.intent, intent)
            XCTAssertEqual(preview.bytes, preview.json.utf8.count)
            XCTAssertFalse(preview.json.contains("elapsedMilliseconds"))
            XCTAssertFalse(preview.json.contains("byteCount"))
            if intent == .sleepVsRun {
                XCTAssertEqual(preview.headline, "Pace · 21 s/km faster")
            }
        }
        model.settings.period = .rolling
        XCTAssertNil(model.preview)
        model.settings.includePlanLength = true
        XCTAssertEqual(model.settings.request.planDays, 14)
        XCTAssertEqual(model.settings.request.history, .rolling(45, .days))
        model.settings.intent = .daily
        XCTAssertNil(model.settings.request.planDays)
        model.settings.length = "0"
        model.run()
        await model.task?.value
        XCTAssertEqual(model.preview?.result.status, .rejected)
        let report = try await repository.report()
        XCTAssertNil(report)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertEqual(AnalysisGroup.sportName("FunctionalStrengthTraining"), "Functional Strength Training")
    }

    @MainActor func testPublicationDeletionAndCancelledReplacement() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let health = HealthViewModel(repository: HealthRepository(root: root))
        let model = health.playground
        let url = try fixture()
        health.picked(.success(url))
        await health.task?.value
        XCTAssertTrue(model.hasImport)
        model.run()
        await model.task?.value
        XCTAssertEqual(model.preview?.result.groups.first?.recorded, 1)
        let old = try XCTUnwrap(model.preview?.json)
        health.picked(.success(url))
        health.cancel()
        await health.task?.value
        XCTAssertEqual(model.preview?.json, old)
        model.run()
        await model.task?.value
        XCTAssertEqual(model.preview?.json, old)
        health.picked(.success(url))
        await health.task?.value
        XCTAssertNil(model.preview)
        model.select(.synthetic)
        model.run()
        await model.task?.value
        XCTAssertEqual(model.preview?.result.groups.first?.recorded, 7)
        model.select(.imported)
        XCTAssertNil(model.preview)
        model.run()
        await model.task?.value
        XCTAssertEqual(model.preview?.json, old)
        health.confirmed(.delete)
        await health.task?.value
        XCTAssertNil(model.preview)
        XCTAssertFalse(model.hasSource)
    }

    @MainActor func testLateCompletionAfterCancellationSettingsOrSnapshotChange() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let report = try await HealthRepository(root: root).replace(from: fixture(), period: .six)
        let (starts, sink) = AsyncStream<Void>.makeStream()
        let service = DelayedAnalysis(started: sink)
        let model = AnalysisPlaygroundModel(imported: service)
        var iterator = starts.makeAsyncIterator()
        for change in 0..<4 {
            model.updateSnapshot(report)
            model.run()
            let task = try XCTUnwrap(model.task)
            _ = await iterator.next()
            XCTAssertTrue(model.running)
            switch change {
            case 0: model.clear()
            case 1: model.settings.metrics.remove(.meanHR)
            case 2: model.updateSnapshot(report)
            default: model.updateSnapshot(nil)
            }
            XCTAssertFalse(model.running)
            await service.finish()
            await task.value
            XCTAssertNil(model.preview)
            XCTAssertNil(model.message)
        }
    }

}
