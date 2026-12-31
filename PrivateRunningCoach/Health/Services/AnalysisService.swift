import Foundation

protocol Analyzing: Sendable {
    func analyze(_ request: AnalysisRequest) async throws -> AnalysisResult
}

struct AnalysisService: Analyzing {

    let reader: any AnalysisReading

    func analyze(_ request: AnalysisRequest) async throws -> AnalysisResult {
        try Task.checkCancellation()

        if let reason = request.rejection {
            return AnalysisResult(request, status: .rejected, reason: reason)
        }

        guard let snapshot = try await reader.analysisSnapshot() else {
            return AnalysisResult(request, status: .unavailable, reason: "No completed snapshot.")
        }

        if let sport = request.sport, !snapshot.allowedSports.contains(sport) {
            return AnalysisResult(request, status: .rejected, reason: "Choose a supported sport.")
        }

        let dates: AnalysisDates
        do {
            dates = try AnalysisDates(snapshot, history: request.history)
        } catch {
            return AnalysisResult(
                request, status: .rejected, reason: "Select ordered dates inside the snapshot.")
        }

        return try await analyze(request, snapshot: snapshot, dates: dates)
    }

    /// Resolve and validate every scope against one publication before reading any records.
    func analyze(_ requests: [AnalysisRequest], snapshot: AnalysisSnapshot) async throws -> [AnalysisResult] {

        guard (1...2).contains(requests.count),
            requests.allSatisfy({ request in
                request.rejection == nil && (request.sport.map(snapshot.allowedSports.contains) ?? true)
            })
        else { throw AnalysisError.invalidDates }

        let dates = try requests.map { try AnalysisDates(snapshot, history: $0.history) }
        var results: [AnalysisResult] = []
        for (request, scope) in zip(requests, dates) {
            try Task.checkCancellation()
            results.append(try await analyze(request, snapshot: snapshot, dates: scope))
        }
        return results
    }

    private func analyze(_ request: AnalysisRequest, snapshot: AnalysisSnapshot, dates: AnalysisDates)
        async throws -> AnalysisResult
    {

        guard let range = dates.actual else {
            return AnalysisResult(
                request, coverage: dates.coverage, status: .unavailable,
                reason: "This period does not intersect the snapshot.")
        }

        let query = AnalysisQuery(request: request, revision: snapshot.revision, dates: dates, range: range)
        try Task.checkCancellation()
        let records = try await reader.records(for: query)
        try Task.checkCancellation()
        let result = try AnalysisCalculation(request: request, dates: dates, range: range).calculate(records)
        try Task.checkCancellation()

        guard await reader.isCurrent(snapshot.revision) else { throw AnalysisError.staleSnapshot }

        return result
    }

}

struct AnalysisCalculation: Sendable {

    let request: AnalysisRequest
    let dates: AnalysisDates
    let range: Range<Date>

    func calculate(_ records: AnalysisRecords) throws -> AnalysisResult {
        var result = AnalysisResult(request, coverage: dates.coverage)
        let workouts = records.workouts
        switch request.intent {
        case .lastRun: lastRun(workouts, into: &result)
        case .compareRun: compare(workouts, into: &result)
        case .runStats: statistics(workouts, into: &result)
        case .runTrend: try trend(workouts, into: &result)
        case .sleepVsRun: try sleepComparison(workouts, into: &result)
        case .daily: try daily(records.days, into: &result)
        case .activity: try activity(workouts, into: &result)
        case .fiveK: fiveK(workouts, into: &result)
        case .plan: try plan(records, into: &result)
        default: result.unavailable("Unsupported analysis.", status: .rejected)
        }
        if request.intent != .daily {
            result.limitations.append("Missing workout records do not imply inactivity.")
            if workouts.contains(where: \.overlap) {
                result.limitations.append(
                    "Same-sport overlaps are flagged and excluded from performance summaries.")
            }
        }
        result.totalEvidence = result.evidence.count + result.omittedEvidence
        return result
    }

    func median(_ values: [Double]) -> Double? {

        guard !values.isEmpty else { return nil }

        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? sorted[mid - 1] / 2 + sorted[mid] / 2 : sorted[mid]
    }

    func sum(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +)
    }

    func mean(_ values: [Double]) -> Double? {
        sum(values).map { $0 / Double(values.count) }
    }

    func difference(
        from first: AnalysisGroup, to last: AnalysisGroup, metrics: [AnalysisMetric],
        roundedPace: Bool = false
    ) -> AnalysisGroup {
        var change = AnalysisGroup(role: .difference)
        for metric in metrics {
            let a = first.fact(metric)
            let b = last.fact(metric)
            var delta: Double?
            if let x = a?.value, let y = b?.value, a?.operation != .subtotal, b?.operation != .subtotal {
                delta = metric == .pace && roundedPace ? y.rounded() - x.rounded() : y - x
            }
            change.facts.append(AnalysisFact(metric, .delta, delta, missing: "Both values are required."))
        }
        return change
    }

}
