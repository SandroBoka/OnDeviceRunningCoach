import Foundation

enum AnalysisIntent: String, Sendable, Codable, CaseIterable {
    case lastRun = "last_run"
    case compareRun = "compare_run"
    case runStats = "run_stats"
    case runTrend = "run_trend"
    case sleepVsRun = "sleep_vs_run"
    case daily, activity
    case fiveK = "five_k"
    case plan
    case general, medical, unsupported
    case clarification = "clarify"

    static let supported: [Self] = [
        .lastRun, .compareRun, .runStats, .runTrend, .sleepVsRun, .daily, .activity, .fiveK, .plan,
    ]

    var metrics: [AnalysisMetric] {
        switch self {
        case .lastRun:
            [.distance, .active, .elapsed, .pace, .meanHR, .maxHR, .power, .priorSleep, .indoor, .flags]
        case .compareRun, .runStats, .runTrend: [.distance, .pace, .meanHR, .power]
        case .sleepVsRun: [.priorSleep, .pace, .meanHR, .power]
        case .daily: AnalysisMetric.allCases.filter { $0.daily != nil || $0 == .workoutCount }
        case .activity: [.active, .distance]
        default: []
        }
    }

    var requiredMetrics: Set<AnalysisMetric> {
        self == .sleepVsRun ? [.priorSleep, .pace] : []
    }
}

enum AnalysisMetric: String, Codable, CaseIterable, Sendable {
    case distance, active, elapsed, pace, meanHR, maxHR, power, priorSleep, indoor, flags
    case sleep, restingHR, hrvSDNN, vo2Max, steps, activeEnergy, walkingRunningDistance
    case dailyMeanHR, dailyMaxHR, runningSpeed, runningPower, workoutCount
    case gps, location

    var daily: HealthMetric? {
        switch self {
        case .sleep: .sleep
        case .restingHR: .resting
        case .hrvSDNN: .hrv
        case .vo2Max: .oxygen
        case .steps: .steps
        case .activeEnergy: .energy
        case .walkingRunningDistance: .distance
        case .dailyMeanHR, .dailyMaxHR: .heartRate
        case .runningSpeed: .speed
        case .runningPower: .power
        default: nil
        }
    }

    var unit: String {
        switch self {
        case .distance: "km"
        case .active, .elapsed: "s"
        case .pace: "s/km"
        case .meanHR, .maxHR: "bpm"
        case .power: "W"
        case .priorSleep: "h"
        case .workoutCount: "workouts"
        default: daily?.unit ?? ""
        }
    }
}

enum AnalysisPeriod: Equatable, Sendable {
    enum Unit: String, Sendable, CaseIterable { case days, weeks, months }
    case whole
    case rolling(Int, Unit)
    case thisWeek, previousWeek, thisMonth, previousMonth
    case custom(Date, Date)
}

enum AnalysisAggregation: String, Codable, Sendable, CaseIterable {
    case median, mean, rollingWeeks, rollingMonths, calendarWeeks, calendarMonths
}

struct AnalysisRequest: Sendable {

    let intent: AnalysisIntent
    let history: AnalysisPeriod
    let metrics: Set<AnalysisMetric>
    let sport: String?
    let aggregation: AnalysisAggregation?
    let planDays: Int?

    init(
        _ intent: AnalysisIntent, history: AnalysisPeriod = .whole, metrics: Set<AnalysisMetric>? = nil,
        sport: String? = nil, aggregation: AnalysisAggregation? = nil, planDays: Int? = nil
    ) {
        self.intent = intent
        self.history = history
        self.metrics = metrics ?? Set(intent.metrics)
        self.sport = sport
        self.aggregation = aggregation ?? (intent == .runTrend ? .rollingWeeks : nil)
        self.planDays = planDays
    }

    var rejection: String? {

        guard AnalysisIntent.supported.contains(intent) else {
            return "This request does not use health data."
        }

        guard metrics.isSubset(of: intent.metrics), intent.requiredMetrics.isSubset(of: metrics) else {
            return "These metrics are not supported for this analysis."
        }

        guard intent.metrics.isEmpty || !metrics.isEmpty else { return "Choose at least one metric." }

        if intent == .compareRun, metrics == [.distance] {
            return "Choose pace, heart rate or power to compare runs."
        }

        guard sport == nil || intent == .activity else { return "Only Activity Summary accepts a sport." }

        if let planDays, intent != .plan || planDays < 1 {
            return "A future length must be a positive number of days for planning."
        }

        switch aggregation {
        case .rollingWeeks, .rollingMonths, .calendarWeeks, .calendarMonths:

            guard intent == .runTrend else { return "Buckets are only available for Running Trend." }

        case .mean, .median:

            guard intent == .runStats, metrics.contains(.meanHR) else {
                return "Choose running statistics with mean heart rate for this operator."
            }

        case nil: break
        }

        if case .rolling(let n, _) = history, !(1...36_525).contains(n) {
            return "Enter a rolling length from 1 to 36,525."
        }

        return nil
    }

}
