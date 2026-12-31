import Foundation

enum AnalysisStatus: String, Codable, Sendable {
    case available, insufficient, unavailable, rejected
}

enum FactOperation: String, Codable, Sendable {
    case recorded, total, subtotal, weightedPace, median, mean, longest, fastest
    case latest, minimum, maximum, split, delta
}

struct AnalysisFact: Codable, Sendable {

    enum Direction: String, Codable, Sendable { case faster, slower, same }

    let metric: AnalysisMetric
    let operation: FactOperation
    let value: Double?
    let unit: String
    let observed: Int?
    let date: String?
    let direction: Direction?
    let unavailable: String?

    init(
        _ metric: AnalysisMetric, _ operation: FactOperation, _ value: Double?, observed: Int? = nil,
        date: String? = nil, missing: String = "No usable measurement."
    ) {
        self.metric = metric
        self.operation = operation
        self.value = value.flatMap { $0.isFinite ? $0 : nil }
        unit = metric.unit
        self.observed = observed
        self.date = date
        if metric == .pace, operation == .delta, let change = self.value {
            direction = change < 0 ? .faster : change > 0 ? .slower : .same
        } else {
            direction = nil
        }
        unavailable = self.value == nil ? missing : nil
    }

}

struct AnalysisGroup: Codable, Sendable {

    enum Role: String, Codable, Sendable {
        case latest, target, reference, peer, difference, running, bucket, firstWindow, finalWindow
        case cohort, below, atOrAbove, comparableRun, daily, activity, sport, qualifying, fastest, recent
        case last7, last28, otherSport, recentSleep, shortest
    }

    enum Indoor: String, Codable, Sendable { case indoor, outdoor, unknown }

    let role: Role
    var period: AnalysisSpan?
    var date: String?
    var sport: String?
    var recorded: Int?
    var eligible: Int?
    var excluded: Int?
    var comparableDays: Int?
    var indoor: Indoor?
    var flags: [String]?
    var facts: [AnalysisFact] = []

    func fact(_ metric: AnalysisMetric, _ operation: FactOperation? = nil) -> AnalysisFact? {
        facts.first { $0.metric == metric && (operation == nil || $0.operation == operation) }
    }

}

/// Groups contain the answer. Repeated evidence (buckets, per-sport rows or individual peers)
/// remains available for drill-down even when only a bounded sample fits in the preview.
struct AnalysisResult: Codable, Sendable {

    static let evidenceLimit = 8

    let schemaVersion: Int
    let intent: AnalysisIntent
    let metrics: [AnalysisMetric]
    let aggregation: AnalysisAggregation?
    let sport: String?
    let planDays: Int?
    let coverage: AnalysisCoverage?
    var status: AnalysisStatus
    var method: String
    var limitations: [String]
    var groups: [AnalysisGroup] = []
    var evidence: [AnalysisGroup] = []
    var omittedEvidence = 0
    var totalEvidence = 0

    init(
        _ request: AnalysisRequest, coverage: AnalysisCoverage? = nil,
        status: AnalysisStatus = .available, reason: String? = nil
    ) {
        schemaVersion = 1
        intent = request.intent
        metrics = request.intent.metrics.filter(request.metrics.contains)
        aggregation = request.aggregation
        sport = coverage == nil ? nil : request.sport
        planDays = request.planDays
        self.coverage = coverage
        self.status = status
        method = ""
        limitations = [reason].compactMap { $0 }
        if coverage?.actual?.partial == true {
            limitations.append("Incomplete coverage. Only the intersection with the snapshot is included.")
        }
    }

    mutating func unavailable(_ reason: String, status: AnalysisStatus = .unavailable) {
        self.status = status
        limitations.append(reason)
    }

    func factsJSON() throws -> Data {
        var preview = self
        let limit = Self.evidenceLimit
        if evidence.count > limit {
            preview.evidence = Array(evidence.prefix(1)) + evidence.suffix(limit - 1)
            preview.omittedEvidence = evidence.count - limit
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(preview)
    }

}
