import Foundation

extension HealthWorkout {

    var knownKM: Double? {
        distance.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    var activeSeconds: Double? {
        active.flatMap { !invalidDuration && $0.isFinite && $0 > 0 ? $0 : nil }
    }

    var timedPace: Double? {

        guard knownKM != nil, activeSeconds != nil, let pace, pace.isFinite, pace > 0 else { return nil }

        return pace
    }

    var comparableDistance: ClosedRange<Double>? {

        guard !overlap, let km = knownKM else { return nil }

        // Include decimal boundary values even when multiplication rounds inward by one ULP.
        return (km * 0.85).nextDown...(km * 1.15).nextUp
    }

    func observed(_ metric: AnalysisMetric) -> Double? {
        let value: Double? =
            switch metric {
            case .distance: knownKM
            case .active: activeSeconds
            case .elapsed: elapsed
            case .pace: timedPace
            case .meanHR: averageHR
            case .maxHR: maximumHR
            case .power: power
            case .priorSleep: priorSleep
            default: nil
            }
        return value.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }

}

extension AnalysisCalculation {

    func event(_ run: HealthWorkout, _ role: AnalysisGroup.Role, metrics: [AnalysisMetric]) -> AnalysisGroup {
        var group = AnalysisGroup(role: role, date: dates.iso(run.start), sport: run.sport)
        for metric in metrics {
            switch metric {
            case .indoor:
                group.indoor = run.indoor.map { $0 ? .indoor : .outdoor } ?? .unknown
            case .flags:
                var flags: [String] = []
                if run.overlap { flags.append("Same-sport overlap") }
                if run.invalidDuration { flags.append("Invalid active duration") }
                for field in run.derived {
                    flags.append("\(field.rawValue) from sample fallback")
                }
                group.flags = flags
            default:
                let reason = metric == .pace ? "Requires positive active time and distance." : "Not recorded."
                group.facts.append(AnalysisFact(metric, .recorded, run.observed(metric), missing: reason))
            }
        }
        return group
    }

    func lastRun(_ runs: [HealthWorkout], into result: inout AnalysisResult) {
        result.method = "Latest recorded start within the selected period. Pace uses active time."

        guard let latest = runs.last else {
            result.unavailable("No recorded runs in this period.")
            return
        }

        let group = event(latest, .latest, metrics: result.metrics)
        result.groups = [group]
        if latest.invalidDuration || group.facts.contains(where: { $0.value == nil }) {
            result.limitations.append("The latest record is incomplete. Missing fields are unavailable.")
        }
    }

    func summary(
        _ runs: [HealthWorkout], role: AnalysisGroup.Role, metrics: [AnalysisMetric],
        period: AnalysisSpan? = nil, extremes: Bool = false
    ) -> AnalysisGroup {
        let eligible = runs.filter { !$0.overlap }
        var group = AnalysisGroup(
            role: role, period: period, recorded: runs.count, eligible: eligible.count,
            excluded: runs.count - eligible.count)
        for metric in metrics {
            switch metric {
            case .active:
                group.facts.append(activityTotal(runs, metric: metric))
            case .distance:
                let values = eligible.compactMap(\.knownKM)
                let operation: FactOperation = values.count == runs.count ? .total : .subtotal
                group.facts.append(AnalysisFact(.distance, operation, sum(values), observed: values.count))
                if extremes {
                    let longest = eligible.filter { $0.knownKM != nil }.max { $0.knownKM! < $1.knownKM! }
                    group.facts.append(
                        AnalysisFact(
                            .distance, .longest, longest?.knownKM, date: longest.map { dates.iso($0.start) }))
                }
            case .pace:
                let timed = eligible.filter { $0.timedPace != nil }
                let km = timed.reduce(0) { $0 + $1.knownKM! }
                let seconds = timed.reduce(0) { $0 + $1.activeSeconds! }
                let pace = km > 0 && km.isFinite ? seconds / km : nil
                group.facts.append(
                    AnalysisFact(
                        .pace, .weightedPace, pace, observed: timed.count,
                        missing: "No non-overlapping run with usable active time and distance."))
                if extremes {
                    let fastest = timed.min { $0.timedPace! < $1.timedPace! }
                    group.facts.append(
                        AnalysisFact(
                            .pace, .fastest, fastest?.timedPace, date: fastest.map { dates.iso($0.start) }))
                }
            case .meanHR, .power:
                let values = eligible.compactMap { $0.observed(metric) }
                group.facts.append(AnalysisFact(metric, .median, median(values), observed: values.count))
                if metric == .meanHR, request.aggregation == .mean {
                    group.facts.append(AnalysisFact(metric, .mean, mean(values), observed: values.count))
                }
            default: break
            }
        }
        return group
    }

    func statistics(_ runs: [HealthWorkout], into result: inout AnalysisResult) {
        result.method =
            "Non-overlapping runs. Weighted pace uses total active seconds and km from the same timed runs. Other averages use per-run means."
        let group = summary(runs, role: .running, metrics: result.metrics, extremes: true)
        result.groups = [group]
        if runs.isEmpty {
            result.unavailable("No recorded runs in this period.")
        } else if group.fact(.distance)?.operation == .subtotal {
            result.limitations.append("Only known non-overlapping distances contribute to the subtotal.")
        }
    }

    func compare(_ runs: [HealthWorkout], into result: inout AnalysisResult) {
        result.method =
            "Latest start vs up to five strictly earlier non-overlapping runs within ±15% across all running environments. Target minus weighted pace (rounded seconds/km) or median per-run means."

        guard let target = runs.last else {
            result.unavailable("No recorded runs in this period.")
            return
        }

        let latest = event(target, .target, metrics: result.metrics)
        result.groups = [latest]

        guard target.comparableDistance != nil else {
            result.unavailable(
                target.overlap
                    ? "The latest run overlaps another run." : "The latest run lacks positive distance.")
            return
        }

        let peers = Array(runs.dropLast().reversed())
        let reference = summary(peers, role: .reference, metrics: result.metrics)
        result.groups.append(reference)

        guard !peers.isEmpty else {
            result.unavailable("No earlier runs match within this period.", status: .insufficient)
            return
        }

        let delta = difference(
            from: reference, to: latest, metrics: result.metrics.filter { $0 != .distance }, roundedPace: true
        )
        result.groups.append(delta)
        result.evidence = peers.map { event($0, .peer, metrics: result.metrics) }
        if peers.count == 1 { result.limitations.append("Single comparison with one prior run.") }
        if delta.facts.allSatisfy({ $0.value == nil }) {
            result.unavailable("No selected measurement is usable on both sides.", status: .insufficient)
        }
    }

    func fiveK(_ runs: [HealthWorkout], into result: inout AnalysisResult) {
        result.method = "Approximately 5 km. Timed whole runs of 4.90–5.10 km inclusive, without overlaps."
        result.limitations.append("No race result or split is inferred.")
        let trials = runs.filter {
            !$0.overlap && $0.knownKM.map((4.90...5.10).contains) == true && $0.timedPace != nil
        }
        result.groups = [
            AnalysisGroup(
                role: .qualifying, recorded: runs.count, eligible: trials.count,
                excluded: runs.count - trials.count)
        ]

        if request.selection == .count { return }

        let shortest = request.selection == .shortestFiveK

        guard
            let fastest = trials.min(by: {
                shortest ? $0.activeSeconds! < $1.activeSeconds! : $0.timedPace! < $1.timedPace!
            })
        else {
            result.unavailable("No qualifying whole runs.")
            return
        }

        let metrics: [AnalysisMetric] = [.distance, .active, .pace]
        result.groups.append(event(fastest, shortest ? .shortest : .fastest, metrics: metrics))
        result.evidence = trials.suffix(4).reversed().map { event($0, .recent, metrics: metrics) }
        result.omittedEvidence = trials.count - result.evidence.count
    }

}
