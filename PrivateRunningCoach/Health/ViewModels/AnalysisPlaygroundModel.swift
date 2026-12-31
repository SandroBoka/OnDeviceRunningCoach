#if DEBUG
import Foundation
import Observation

struct AnalysisSettings: Equatable {

    enum Period: String, CaseIterable {
        case whole = "Whole snapshot"
        case seven = "Last 7 days"
        case twentyEight = "Last 28 days"
        case ninety = "Last 90 days"
        case rolling = "Rolling length"
        case thisWeek = "This week through anchor"
        case previousWeek = "Previous calendar week"
        case thisMonth = "This month through anchor"
        case previousMonth = "Previous calendar month"
        case custom = "Custom dates"
    }

    var intent: AnalysisIntent = .runStats {
        didSet { metrics = Set(intent.metrics) }
    }
    var metrics = Set(AnalysisIntent.runStats.metrics)
    var period: Period = .whole
    var length = "45"
    var unit: AnalysisPeriod.Unit = .days
    var first = Date.distantPast
    var last = Date.distantPast
    var sport: String?
    var buckets: AnalysisAggregation = .rollingWeeks
    var heartRate: AnalysisAggregation = .median
    var includePlanLength = false
    var planLength = "14"

    var history: AnalysisPeriod {
        switch period {
        case .whole: .whole
        case .seven: .rolling(7, .days)
        case .twentyEight: .rolling(28, .days)
        case .ninety: .rolling(90, .days)
        case .rolling: .rolling(Int(length) ?? 0, unit)
        case .thisWeek: .thisWeek
        case .previousWeek: .previousWeek
        case .thisMonth: .thisMonth
        case .previousMonth: .previousMonth
        case .custom: .custom(first, last)
        }
    }

    var showHeartRate: Bool { intent == .runStats && metrics.contains(.meanHR) }

    var request: AnalysisRequest {
        AnalysisRequest(
            intent, history: history, metrics: metrics, sport: intent == .activity ? sport : nil,
            aggregation: intent == .runTrend ? buckets : showHeartRate ? heartRate : nil,
            planDays: intent == .plan && includePlanLength ? Int(planLength) ?? 0 : nil)
    }

    mutating func set(_ metric: AnalysisMetric, enabled: Bool) {
        if enabled {
            metrics.insert(metric)
        } else {
            metrics.remove(metric)
        }
    }

}

struct AnalysisPreview: Sendable {

    let result: AnalysisResult
    let json: String
    let bytes: Int
    let elapsed: Duration

    static func compute(_ request: AnalysisRequest, using service: any Analyzing) async throws -> Self {
        let start = ContinuousClock.now
        let result = try await service.analyze(request)
        let elapsed = start.duration(to: .now)
        try Task.checkCancellation()
        let data = try result.factsJSON()
        return Self(
            result: result, json: String(decoding: data, as: UTF8.self), bytes: data.count, elapsed: elapsed)
    }

}

@MainActor @Observable
final class AnalysisPlaygroundModel {

    enum Source: String {
        case imported = "Imported snapshot"
        case synthetic = "Synthetic example"
    }

    private let imported: any Analyzing
    private var report: HealthReport?
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    private(set) var source: Source = .imported
    private(set) var preview: AnalysisPreview?
    private(set) var message: String?
    private(set) var running = false
    var settings = AnalysisSettings() {
        didSet {
            if oldValue != settings { clear() }
        }
    }

    init(imported: any Analyzing) {
        self.imported = imported
    }

    var hasImport: Bool { report != nil }
    var hasSource: Bool { source == .synthetic || hasImport }
    var sports: [String] {
        source == .synthetic
            ? SyntheticAnalysis.example.snapshot.allowedSports
            : Set(report?.sports.keys.map { $0 } ?? []).union(["Cycling", "Running"]).sorted()
    }

    var zone: TimeZone {
        source == .synthetic
            ? HealthTime.zone : TimeZone(identifier: report?.timeZone ?? "") ?? HealthTime.zone
    }

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 2
        return calendar
    }

    var snapshotLabel: String? {
        let example = source == .synthetic
        let start = example ? SyntheticAnalysis.example.snapshot.firstDay : report?.firstDay
        let end = example ? SyntheticAnalysis.example.snapshot.lastDay : report?.lastDay

        guard let start, let end else { return nil }

        let style = Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: calendar, timeZone: zone)
        return
            "\(start.formatted(style)) – \(end.formatted(style)) · \(zone.identifier)\nHistory anchor · \(end.formatted(style))"
    }

    func updateSnapshot(_ report: HealthReport?) {
        self.report = report
        resetScope()
    }

    func select(_ source: Source) {

        guard source != self.source, source == .synthetic || hasImport else { return }

        self.source = source
        resetScope()
    }

    private func resetScope() {
        clear()
        settings.sport = nil
        settings.first =
            source == .synthetic
            ? SyntheticAnalysis.example.snapshot.firstDay : report?.firstDay ?? .distantPast
        settings.last =
            source == .synthetic
            ? SyntheticAnalysis.example.snapshot.lastDay : report?.lastDay ?? .distantPast
    }

    func run() {

        guard hasSource, !running else { return }

        clear()
        let request = settings.request
        let service = source == .synthetic ? AnalysisService(reader: SyntheticAnalysis.example) : imported
        running = true
        task = Task {
            do {
                let output = try await AnalysisPreview.compute(request, using: service)

                guard !Task.isCancelled else { return }

                self.preview = output
            } catch {

                guard !Task.isCancelled else { return }

                self.message =
                    error is AnalysisError
                    ? "The snapshot changed. Run the analysis again."
                    : "Could not read the selected summaries. Try again."
            }
            self.running = false
            self.task = nil
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        running = false
        preview = nil
        message = nil
    }

}
#endif
