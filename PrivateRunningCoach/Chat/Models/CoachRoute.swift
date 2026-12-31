import Foundation

enum RouteMetric: String, Codable, Hashable, Sendable {
    case pace, distance, duration, date, count, hr, power, sleep, hrv, vo2, steps, energy, cycling
    case resting = "rest_hr"
    case combined = "walk_run"

    static let daily: Set<Self> = [.sleep, .resting, .hrv, .vo2, .steps, .energy, .combined]
}

struct CoachRoute: Codable, Equatable, Sendable {

    let intent: AnalysisIntent
    let period: String
    let metrics: [RouteMetric]

    init(_ intent: AnalysisIntent, _ period: String = "none", _ metrics: [RouteMetric] = []) {
        self.intent = intent
        self.period = period
        self.metrics = metrics
    }

    var readsHealth: Bool { AnalysisIntent.supported.contains(intent) }

    var valid: Bool {

        guard readsHealth else { return period == "none" && metrics.isEmpty }

        guard period != "none", Self.validPeriod(period), metrics.count <= 8,
            Set(metrics).count == metrics.count
        else { return false }

        if period == "latest", ![.daily, .activity, .lastRun].contains(intent) { return false }

        let allowed: Set<RouteMetric>
        switch intent {
        case .lastRun: allowed = [.distance, .pace, .duration, .hr, .power, .sleep, .date]
        case .compareRun: allowed = [.pace, .hr, .power, .distance, .duration]
        case .runStats, .runTrend: allowed = [.count, .distance, .pace, .duration, .hr, .power, .date]
        case .daily: return !metrics.isEmpty && Set(metrics).isSubset(of: RouteMetric.daily)
        case .activity: allowed = [.date, .count, .cycling, .duration, .distance]
        case .sleepVsRun:
            return metrics.contains(.sleep) && Set(metrics).isSubset(of: [.sleep, .pace, .hr, .power])
        case .fiveK: allowed = [.duration, .pace, .date, .count, .distance]
        case .plan: return metrics.isEmpty
        default: return false
        }
        return Set(metrics).isSubset(of: allowed)
    }

    static func validPeriod(_ label: String) -> Bool {

        if ["latest", "history", "today", "yesterday", "this_week", "last_week", "this_month", "last_month"]
            .contains(label)
        {
            return true
        }

        guard label.range(of: #"^[1-9][0-9]{0,3}[dwm]$"#, options: .regularExpression) != nil,
            let n = Int(label.dropLast())
        else { return false }

        // Bound weeks and months to the importer's maximum century of coverage.
        return n <= (label.last == "m" ? 1200 : label.last == "w" ? 5217 : 9999)
    }

    /// The grammar fixes key order and permits only simple ASCII strings. Check the entire
    /// shape before decoding because JSONDecoder alone accepts repeated and unknown keys.
    static func decode(_ text: String) throws -> [Self] {
        struct Envelope: Decodable {

            let routes: [CoachRoute]

        }

        let word = #""[a-z0-9_]+""#
        let route =
            #"\{\s*"intent"\s*:\s*"# + word + #"\s*,\s*"period"\s*:\s*"# + word
            + #"\s*,\s*"metrics"\s*:\s*\[\s*(?:"# + word + #"(?:\s*,\s*"# + word + #"){0,7})?\s*\]\s*\}"#
        let object =
            #"\A\s*\{\s*"routes"\s*:\s*\[\s*"# + route + #"(?:\s*,\s*"# + route + #")?\s*\]\s*\}\s*\z"#

        guard text.utf8.count <= 2048, text.range(of: object, options: .regularExpression) != nil else {
            throw CoachError.decode
        }

        let routes = try JSONDecoder().decode(Envelope.self, from: Data(text.utf8)).routes

        guard routes.allSatisfy(\.valid),
            routes.count == 1 || routes.allSatisfy(\.readsHealth) && routes.first != routes.last
        else {
            throw CoachError.decode
        }

        return routes
    }

}

struct CoachUsage: Codable, Sendable {

    let input: Int?
    let output: Int

}

struct CoachGeneration: Sendable {

    let text: String
    let finish: FinishReason?
    let usage: CoachUsage

}
