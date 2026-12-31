import Foundation

private extension AnalysisSpan {

    var coachLabel: String { first == last ? first : "\(first) to \(last)" }

}

private extension AnalysisMetric {

    var coachLabel: String {
        switch self {
        case .distance: "distance"
        case .active: "active time"
        case .elapsed: "elapsed time"
        case .pace: "pace"
        case .meanHR: "mean HR"
        case .maxHR: "maximum HR"
        case .priorSleep: "preceding sleep"
        case .power: "mean power"
        case .sleep: "sleep"
        case .hrvSDNN: "HRV (SDNN)"
        case .restingHR: "resting heart rate"
        case .walkingRunningDistance: "walking and running distance"
        case .activeEnergy: "active energy"
        case .vo2Max: "VO₂ max"
        default: rawValue
        }
    }

}

private extension AnalysisFact {

    var quantity: String {

        guard let value else { return "unavailable" }

        let number = operation == .delta ? abs(value) : value

        guard number >= 0, number < Double(Int32.max) else { return "unavailable" }

        let digits = metric == .distance && operation == .recorded ? 2 : 0
        let formatted = number.formatted(
            .number.locale(Locale(identifier: "en_US_POSIX"))
                .grouping(.never).precision(.fractionLength(digits...2)))
        switch metric {
        case .pace: return operation == .delta ? "\(formatted) s/km" : HealthFormatter.pace(number)
        case .elapsed, .active:
            let seconds = Int(number.rounded())

            if seconds >= 3600 {
                return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            }

            return String(format: "%d:%02d", seconds / 60, seconds % 60)
        case .sleep, .priorSleep:
            return formatted + (formatted.contains(".") ? " decimal hours" : number == 1 ? " hour" : " hours")
        default: return "\(formatted) \(unit)"
        }
    }

    var descriptionForCoach: String {

        if operation == .delta, let value {
            let direction = direction?.rawValue ?? (value > 0 ? "above" : value < 0 ? "below" : "unchanged")
            return "\(metric.coachLabel) \(value == 0 ? "unchanged" : quantity + " " + direction)"
        }

        let prefix: String =
            switch operation {
            case .recorded, .delta: ""
            case .weightedPace: "weighted "
            case .split: "median split for "
            case .median where metric == .meanHR || metric == .power, .mean where metric == .meanHR:
                "\(operation.rawValue) of per-run "
            default: "\(operation.rawValue) "
            }
        let count = observed.map { " (n=\($0))" } ?? ""
        return prefix + metric.coachLabel + " " + quantity + count + (date.map { " on \($0)" } ?? "")
    }

}

/// Both the model and the disclosure use these same selected facts. No record IDs or raw rows.
struct CoachEvidence: Encodable, Sendable {

    let period: String
    let findings: [String]
    let limits: [String]
    private(set) var detail: String?
    let quantities: [String]
    let comparisons: [String]

    enum CodingKeys: CodingKey { case period, findings, limits, detail }

    var summary: String { (findings + [period] + limits).filter { !$0.isEmpty }.joined(separator: " ") }

    init(_ result: AnalysisResult, scope: CoachScope, index: Int?) {
        let title = index.map { "Result \($0). " } ?? ""
        if let coverage = result.coverage {
            let requested = coverage.requested.coachLabel
            if let actual = coverage.actual {
                period =
                    (actual.partial ? "Requested \(requested). Partial coverage. " : "")
                    + "Covered \(actual.coachLabel)."
            } else {
                period = "Requested \(requested). No coverage. Snapshot ends \(coverage.anchor)."
            }
        } else {
            period = "No coverage available."
        }
        var notes = result.limitations
        if result.intent == .compareRun || result.intent == .sleepVsRun {
            notes.append("All running environments are eligible within ±15% of the reference distance.")
        }
        if result.intent == .plan {
            let length = result.planDays.map { " for \($0) future days" } ?? ""
            notes.append("Historical summary only. Training plan generation\(length) is unavailable.")
        }
        var lines: [String] = []
        var values: [String] = []
        var changes: [String] = []
        let selected = scope.route.metrics
        let plan = result.intent == .plan
        let countOnly = selected.contains(.count) && selected.allSatisfy { $0 == .count || $0 == .cycling }
        var groups = result.groups
        if result.intent == .activity && !scope.mostRecent {
            groups += result.evidence.prefix(AnalysisResult.evidenceLimit)
            if result.evidence.count > AnalysisResult.evidenceLimit {
                notes.append("Only the first \(AnalysisResult.evidenceLimit) sports are shown.")
            }
        }
        if result.intent == .fiveK && !countOnly
            && (scope.mostRecent || scope.text.mentions(#"\blast (?:recorded )?(?:5|five)[ -]?k"#))
        {
            groups.removeAll { $0.role == .fastest || $0.role == .shortest }
            groups += result.evidence.prefix(1)
        }
        for group in groups {
            var facts = group.facts
            let count = group.recorded ?? 0
            let measured = group.eligible ?? 0
            let span = group.period.map { " (\($0.coachLabel))" } ?? ""
            let date = group.date.map { " on \($0)" } ?? ""
            var subject: String
            switch group.role {
            case .target: subject = "Latest run" + date
            case .latest:

                if plan || result.intent == .activity && !scope.mostRecent { continue }

                subject =
                    "Latest " + (group.sport == "Running" ? "run" : (group.sport ?? "workout") + " workout")
                    + date
            case .reference: subject = "\(count) earlier comparable runs"
            case .difference:
                facts.removeAll { $0.metric == .priorSleep }
                changes = facts.compactMap { fact in

                    guard let value = fact.value, value != 0 else { return nil }

                    return fact.quantity + " " + (fact.direction?.rawValue ?? (value > 0 ? "above" : "below"))
                }
                switch result.intent {
                case .sleepVsRun: subject = "Higher-sleep group compared with the lower-sleep group"
                case .compareRun: subject = "Latest run compared with the earlier runs"
                default: subject = "Final window compared with the first"
                }
            case .cohort: subject = "\(group.comparableDays ?? 0) comparable dates"
            case .below: subject = "Below the sleep split (\(count) dates)"
            case .atOrAbove: subject = "At or above the sleep split (\(count) dates)"
            case .daily:
                subject = "\(measured) of \(count) measured days"
                facts = facts.filter { $0.operation == scope.dailyOperation($0.metric) }
                if scope.measuredDays {
                    subject =
                        "\(facts.first?.metric.coachLabel ?? "Metric") measured on \(measured) of \(count) days"
                    facts = []
                }
            case .running, .firstWindow, .finalWindow, .last7, .last28:
                let window =
                    group.role == .firstWindow
                    ? "First window, " : group.role == .finalWindow ? "Final window, " : ""
                subject = window + "\(count) recorded runs" + span
                facts = facts.filter { fact in
                    switch fact.metric {
                    case .distance:
                        return fact.operation == .longest
                            ? !plan && scope.text.contains("longest")
                            : plan || !scope.text.contains("longest") || scope.text.contains("total")
                    case .pace:
                        return fact.operation == .fastest
                            ? !plan && scope.text.contains("fastest")
                            : plan || !scope.text.contains("fastest") || scope.average
                    case .meanHR: return !plan && (fact.operation == .mean) == (result.aggregation == .mean)
                    default: return !plan
                    }
                }
            case .recentSleep: subject = "Sleep measured on \(measured) of \(count) days" + span
            case .qualifying:
                subject = "\(measured) qualifying whole runs of 4.90–5.10 km out of \(count) recorded runs"
            case .shortest, .fastest, .recent:
                subject =
                    (group.role == .recent
                        ? "Latest qualifying run"
                        : group.role == .shortest ? "Shortest active time" : "Fastest pace") + date
                if !selected.isEmpty {
                    facts = facts.filter {
                        $0.metric == .active && selected.contains(.duration)
                            || $0.metric == .pace && selected.contains(.pace)
                            || $0.metric == .distance && selected.contains(.distance)
                    }
                }
            case .activity:
                let sport = plan ? "non-running " : result.sport.map { $0 + " " } ?? ""
                subject = "\(count) recorded \(sport)workouts" + span
            case .sport:

                if countOnly || group.sport == result.sport && !selected.contains(.distance) { continue }

                subject = "\(count) \(group.sport ?? "other") workouts"
                if group.sport == result.sport { facts.removeAll { $0.metric == .active } }
            default: continue
            }
            if facts.contains(where: { $0.value == nil && $0.observed != nil })
                && result.intent == .sleepVsRun
            {
                let reason = "Each outcome needs three usable dates per group."
                if !notes.contains(reason) { notes.append(reason) }
            }
            let body =
                facts.map { fact in
                    var description = fact.descriptionForCoach
                    if result.intent == .compareRun && fact.operation == .delta && fact.metric != .pace,
                        let delta = fact.value, delta != 0
                    {
                        description += " the peer median"
                    }
                    return description
                }
                .joined(separator: ", ")
            lines.append(subject + (body.isEmpty ? "" : " — " + body) + ".")
            if countOnly { values.append(String(group.role == .qualifying ? measured : count)) }
            if selected.contains(.date), let date = group.date { values.append(date) }
            values += facts.filter { $0.value != nil }.map(\.quantity)
        }
        if lines.isEmpty {
            let names = result.metrics.map(\.coachLabel)
            if !names.isEmpty { lines.append("Requested " + names.joined(separator: ", ") + ".") }
        }
        findings = [(title + lines.joined(separator: " ")).trimmingCharacters(in: .whitespaces)]
        quantities = values
        comparisons = changes
        limits = notes
        detail = result.coverage.map { "Local dates in \($0.timeZone)." }
    }

    func compact() -> Self {
        var copy = self
        copy.detail = nil
        return copy
    }

}
