#if DEBUG
import Foundation

extension AnalysisIntent {

    var title: String {
        switch self {
        case .lastRun: "Last Run"
        case .compareRun: "Compare Runs"
        case .runStats: "Running Statistics"
        case .runTrend: "Running Trend"
        case .sleepVsRun: "Sleep and Running"
        case .daily: "Daily Metrics"
        case .activity: "Activity Summary"
        case .fiveK: "5K Analysis"
        case .plan: "Training History for Planning"
        default: "Unsupported"
        }
    }

    var evidenceTitle: String {
        switch self {
        case .compareRun: "Reference runs"
        case .runTrend: "Time buckets"
        case .sleepVsRun: "Comparable dates"
        case .activity: "Breakdown by sport"
        case .fiveK: "Most recent qualifying runs"
        case .plan: "Other sports in the last 28 days"
        default: "Evidence"
        }
    }

}

extension AnalysisMetric {

    var title: String {
        switch self {
        case .distance: "Distance"
        case .active: "Active time"
        case .elapsed: "Elapsed time"
        case .pace: "Pace"
        case .meanHR: "Run mean HR"
        case .maxHR: "Run maximum HR"
        case .power: "Run mean power"
        case .priorSleep: "Preceding sleep"
        case .indoor: "Indoor category"
        case .flags: "Import flags"
        case .dailyMeanHR: "Daily mean heart rate"
        case .dailyMaxHR: "Daily maximum heart rate"
        case .workoutCount: "Recorded workouts"
        default: daily?.title ?? "Unsupported"
        }
    }

}

extension AnalysisSpan {

    var description: String {
        let dates = first == last ? first : "\(first) – \(last)"
        return dates + (partial ? " · partial" : "")
    }

}

extension AnalysisPreview {

    var duration: String {
        let parts = elapsed.components
        let ms = Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
        return HealthFormatter.value(ms, "ms")
    }

    var size: String { "\(bytes.formatted()) UTF-8 bytes" }

    var status: String {
        switch result.status {
        case .available: "Results"
        case .insufficient: "Insufficient data"
        case .unavailable: "Unavailable"
        case .rejected: "Check your selection"
        }
    }

    var headline: String? {

        guard result.status == .available else { return nil }

        let first = result.groups.first
        switch result.intent {
        case .lastRun: return first?.date
        case .compareRun, .sleepVsRun, .runTrend:
            let differences = result.groups.first { $0.role == .difference }?.facts.filter { $0.value != nil }
            let delta = differences?.first { $0.metric == .pace } ?? differences?.first
            return delta.map { "\($0.metric.title) · \($0.displayValue)" }
        case .runStats, .plan: return "\(first?.recorded ?? 0) recorded runs"
        case .fiveK: return "\(first?.eligible ?? 0) whole runs of approximately 5 km"
        case .activity: return "\(first?.recorded ?? 0) recorded workouts"
        case .daily:
            return
                "\(result.groups.filter { $0.eligible != 0 }.count) of \(result.groups.count) metrics measured"
        default: return nil
        }
    }

}

extension AnalysisFact {

    var label: String {
        let name =
            switch operation {
            case .recorded: metric.title
            case .weightedPace: "Weighted pace"
            case .fastest: "Fastest pace"
            case .longest: "Longest run"
            case .split: "Sleep split"
            case .delta: metric.title
            case .subtotal: "\(metric.title) · observed subtotal"
            default: "\(metric.title) · \(operation.rawValue)"
            }
        return name + (date.map { " · \($0)" } ?? "")
    }

    var displayValue: String {

        guard let value else { return "Unavailable" }

        if let direction {
            return HealthFormatter.value(abs(value), unit) + " " + direction.rawValue
        }

        if metric == .pace { return HealthFormatter.pace(value) }

        if (metric == .active || metric == .elapsed) && value < Double(Int32.max) {
            return HealthFormatter.duration(value)
        }

        return (operation == .delta && value > 0 ? "+" : "") + HealthFormatter.value(value, unit)
    }

    func detail(outOf total: Int?) -> String? {
        var lines: [String] = []
        if let observed, let total, total > 0 {
            lines.append("\(observed) of \(total) usable")
        }
        if let unavailable { lines.append(unavailable) }
        return lines.isEmpty ? nil : lines.joined(separator: " · ")
    }

}

extension AnalysisGroup {

    static func sportName(_ id: String) -> String {
        id.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
    }

    var title: String {
        let name =
            switch role {
            case .latest: "Latest workout"
            case .target: "Target run"
            case .peer: "Earlier run"
            case .reference: "Reference group"
            case .difference: "Difference"
            case .running: "Running summary"
            case .bucket: "Bucket"
            case .firstWindow: "First window"
            case .finalWindow: "Final window"
            case .cohort: "Comparable dates"
            case .below: "Below median sleep"
            case .atOrAbove: "At or above median sleep"
            case .comparableRun: "Selected run"
            case .daily: facts.first?.metric.title ?? "Daily metric"
            case .activity: period == nil ? "All selected workouts" : "Non-running workouts"
            case .sport, .otherSport: "Sport"
            case .qualifying: "Approximately 5 km"
            case .fastest: "Fastest qualifying run"
            case .shortest: "Shortest qualifying active time"
            case .recent: "Qualifying run"
            case .last7: "Final 7 days"
            case .last28: "Final 28 days"
            case .recentSleep: "Final 7 days of sleep"
            }
        return [name, sport.map(Self.sportName), date].compactMap { $0 }.joined(separator: " · ")
    }

    var counts: String? {

        guard let recorded else { return nil }

        if role == .daily || role == .recentSleep {
            return "\(eligible ?? 0) of \(recorded) days measured"
        }

        if role == .below || role == .atOrAbove { return "\(recorded) dates" }

        var lines = ["\(recorded) recorded"]
        if let eligible { lines.append("\(eligible) eligible") }
        if let excluded { lines.append("\(excluded) excluded") }
        if let comparableDays { lines.append("\(comparableDays) comparable days") }
        return lines.joined(separator: " · ")
    }

    var flagDescription: String? {
        flags.map { $0.isEmpty ? "None" : $0.joined(separator: ", ") }
    }

}
#endif
