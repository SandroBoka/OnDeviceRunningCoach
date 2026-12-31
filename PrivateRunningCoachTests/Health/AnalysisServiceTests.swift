import XCTest

@testable import PrivateRunningCoach

private actor CountingReader: AnalysisReading {

    private let current: Bool
    private(set) var snapshots = 0
    private(set) var reads = 0

    init(current: Bool = true) {
        self.current = current
    }

    func analysisSnapshot() async throws -> AnalysisSnapshot? {
        snapshots += 1
        return SyntheticAnalysis.example.snapshot
    }

    func records(for query: AnalysisQuery) async throws -> AnalysisRecords {
        reads += 1
        return try await SyntheticAnalysis.example.records(for: query)
    }

    func isCurrent(_ revision: UUID) async -> Bool { current }

}

final class AnalysisServiceTests: XCTestCase {

    func testRejectedAndEmptyScopesDoNotReadRecords() async throws {
        let reader = CountingReader()
        let service = AnalysisService(reader: reader)
        let requests: [AnalysisRequest] = [
            .init(.unsupported), .init(.general), .init(.clarification), .init(.medical),
            .init(.runStats, metrics: [.gps]), .init(.activity, metrics: [.distance, .location]),
            .init(.daily, metrics: [.pace]), .init(.lastRun, metrics: []),
            .init(.runTrend, aggregation: .mean), .init(.runStats, aggregation: .rollingMonths),
            .init(.runTrend, sport: "Cycling"), .init(.plan, planDays: 0), .init(.lastRun, planDays: 7),
            .init(.daily, history: .rolling(-1, .days)), .init(.sleepVsRun, metrics: [.meanHR]),
        ]
        for request in requests {
            let result = try await service.analyze(request)
            XCTAssertEqual(result.status, .rejected)
            XCTAssertTrue(result.groups.isEmpty)
        }
        let metadata = await reader.snapshots
        XCTAssertEqual(metadata, 0)
        let badSport = try await service.analyze(AnalysisRequest(.activity, sport: "GPS"))
        let invalid = try await service.analyze(
            AnalysisRequest(.daily, history: .custom(.distantPast, .distantFuture)))
        let outside = try await service.analyze(AnalysisRequest(.runStats, history: .previousMonth))
        XCTAssertEqual(badSport.status, .rejected)
        XCTAssertEqual(invalid.status, .rejected)
        XCTAssertEqual(outside.status, .unavailable)
        let reads = await reader.reads
        XCTAssertEqual(reads, 0)
    }

    func testStaleReadIsNotReturned() async throws {
        let service = AnalysisService(reader: CountingReader(current: false))
        do {
            _ = try await service.analyze(AnalysisRequest(.runStats))
            XCTFail("Published a result from a replaced snapshot")
        } catch AnalysisError.staleSnapshot {}
    }

    func testAllIntentsUseIsolatedImportedSummaries() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "SyntheticHealth", withExtension: "zip"))
        let repository = HealthRepository(root: root)
        _ = try await repository.replace(from: source, period: .six)
        let service = AnalysisService(reader: repository)
        for intent in AnalysisIntent.supported {
            let result = try await service.analyze(AnalysisRequest(intent))
            XCTAssertNotEqual(result.status, .rejected)
            XCTAssertEqual(result.coverage?.actual?.days, 183)
            XCTAssertNoThrow(try result.factsJSON())
            switch intent {
            case .lastRun:
                XCTAssertEqual(result.groups.first?.fact(.priorSleep)?.value, 6.5)
            case .daily:
                let sleep = result.groups.first { $0.fact(.sleep) != nil }
                XCTAssertEqual(sleep?.fact(.sleep, .median)?.value, 7)
            case .plan:
                XCTAssertEqual(result.groups.first { $0.role == .recentSleep }?.fact(.sleep)?.value, 7)
            case .runStats:
                XCTAssertEqual(result.groups.first?.fact(.pace)?.value, 350)
            default: break
            }
        }
        try await repository.deleteAll()
        let result = try await service.analyze(AnalysisRequest(.lastRun))
        XCTAssertEqual(result.status, .unavailable)
    }

}
