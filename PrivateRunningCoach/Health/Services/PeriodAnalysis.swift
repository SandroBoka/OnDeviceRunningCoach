import Foundation

extension AnalysisCalculation {

    func trend(_ runs: [HealthWorkout], into result: inout AnalysisResult) throws {
        result.method =
            "Non-overlapping runs by start day. Weighted pace and median per-run means. Final minus first over equal, disjoint windows up to 28 days. Negative pace change means faster."
        let buckets = try dates.bins(range, by: request.aggregation ?? .rollingWeeks)
        var remaining = runs[...]
        for (window, partial) in buckets {
            try Task.checkCancellation()
            let slice = remaining.prefix { $0.start < window.upperBound }
            remaining = remaining.dropFirst(slice.count)
            result.evidence.append(
                summary(
                    Array(slice), role: .bucket, metrics: result.metrics,
                    period: dates.span(window, partial: partial)))
        }
        let length = min(28, dates.length(range) / 2)

        guard length > 0 else {
            result.unavailable(
                "Two covered days are required for an endpoint comparison.", status: .insufficient)
            return
        }

        let first = range.lowerBound..<dates.adding(length, to: range.lowerBound)
        let last = dates.final(length, in: range)
        let a = summary(
            runs.filter { first.contains($0.start) }, role: .firstWindow, metrics: result.metrics,
            period: dates.span(first))
        let b = summary(
            runs.filter { last.contains($0.start) }, role: .finalWindow, metrics: result.metrics,
            period: dates.span(last))
        let change = difference(from: a, to: b, metrics: result.metrics)
        result.groups = [a, b, change]
        if change.facts.allSatisfy({ $0.value == nil }) {
            result.unavailable("No selected metric has comparable endpoints.", status: .insufficient)
        }
        if result.evidence.contains(where: { $0.recorded == 0 }) {
            result.limitations.append("Empty buckets have no recorded runs. Measurements remain unavailable.")
        }
    }

    func daily(_ days: [HealthDay], into result: inout AnalysisResult) throws {
        result.method =
            "Per-metric coverage and statistics over measured days. Subtotals include only observed additive values."
        if result.metrics.count > 1 {
            result.limitations.append(
                "Metrics may cover different dates. No pairing or relationship is assumed.")
        }
        for metric in result.metrics {
            try Task.checkCancellation()
            var values: [Double] = []
            var latest: Date?
            for day in days {
                let value: Double? =
                    switch metric {
                    case .dailyMaxHR: day.maximumHR
                    case .workoutCount: Double(day.workoutCount)
                    default: metric.daily.flatMap { day.values[$0] }
                    }
                if let value, value.isFinite {
                    values.append(value)
                    latest = day.date
                }
            }
            var group = AnalysisGroup(
                role: .daily, recorded: dates.length(range), eligible: values.count,
                excluded: dates.length(range) - values.count)
            group.facts = [
                AnalysisFact(metric, .latest, values.last, date: latest.map(dates.iso)),
                AnalysisFact(metric, .median, median(values)),
                AnalysisFact(metric, .mean, mean(values)),
                AnalysisFact(metric, .minimum, values.min()),
                AnalysisFact(metric, .maximum, values.max()),
            ]
            if metric.daily?.additive == true || metric == .workoutCount {
                group.facts.append(AnalysisFact(metric, .subtotal, sum(values)))
            }
            result.groups.append(group)
        }
        if result.groups.allSatisfy({ $0.eligible == 0 }) {
            result.unavailable("No measured days for the selected metrics.")
        }
    }

    func activity(_ workouts: [HealthWorkout], into result: inout AnalysisResult) throws {
        result.method =
            "Recorded starts by sport. Active time and sport-specific distance use available non-overlapping workouts."
        var total = AnalysisGroup(role: .activity, recorded: workouts.count)
        if request.metrics.contains(.active) {
            total.facts = [activityTotal(workouts, metric: .active)]
        }
        result.groups = [total]

        if request.selection == .count { return }

        guard let latest = workouts.last else {
            result.unavailable("No workouts recorded for this selection.")
            return
        }

        let event = event(latest, .latest, metrics: result.metrics)

        if request.selection == .latestActivity {
            result.groups = [event]
            return
        }

        result.groups.append(event)
        let sports = Dictionary(grouping: workouts, by: \.sport)
        for sport in sports.keys.sorted() {
            try Task.checkCancellation()
            let rows = sports[sport]!
            var group = AnalysisGroup(role: .sport, sport: sport, recorded: rows.count)
            group.facts = result.metrics.map { activityTotal(rows, metric: $0) }
            result.evidence.append(group)
        }
    }

    func activityTotal(_ rows: [HealthWorkout], metric: AnalysisMetric) -> AnalysisFact {
        let values = rows.compactMap { $0.overlap ? nil : $0.observed(metric) }
        return AnalysisFact(
            metric, values.count == rows.count ? .total : .subtotal, sum(values), observed: values.count)
    }

    func plan(_ records: AnalysisRecords, into result: inout AnalysisResult) throws {
        result.method =
            "Historical evidence only. Running summaries use weighted pace and median per-run means. The future length does not change the history."
        let runs = records.workouts.filter(\.running)
        let metrics = AnalysisIntent.runStats.metrics
        let week = dates.final(7, in: range)
        let month = dates.final(28, in: range)
        let weekSpan = dates.span(week, partial: dates.length(week) < 7)
        let monthSpan = dates.span(month, partial: dates.length(month) < 28)
        result.groups = [summary(runs, role: .running, metrics: metrics, extremes: true)]
        if let latest = runs.last {
            result.groups.append(event(latest, .latest, metrics: AnalysisIntent.lastRun.metrics))
        } else {
            result.limitations.append("No recorded runs in the selected history.")
        }
        result.groups.append(
            summary(
                runs.filter { week.contains($0.start) }, role: .last7, metrics: metrics, period: weekSpan))
        result.groups.append(
            summary(
                runs.filter { month.contains($0.start) }, role: .last28, metrics: metrics, period: monthSpan))
        let sleep = records.days.compactMap { $0.values[.sleep] }.filter(\.isFinite)
        result.groups.append(
            AnalysisGroup(
                role: .recentSleep, period: weekSpan, recorded: weekSpan.days, eligible: sleep.count,
                excluded: weekSpan.days - sleep.count, facts: [AnalysisFact(.sleep, .median, median(sleep))]))
        let others = records.workouts.filter { !$0.running && month.contains($0.start) }
        result.groups.append(AnalysisGroup(role: .activity, period: monthSpan, recorded: others.count))
        let counts = Dictionary(grouping: others, by: \.sport)
        for sport in counts.keys.sorted() {
            try Task.checkCancellation()
            result.evidence.append(
                AnalysisGroup(role: .otherSport, sport: sport, recorded: counts[sport]?.count))
        }
        if runs.isEmpty && others.isEmpty && sleep.isEmpty {
            result.unavailable("No recorded evidence for this history.")
        }
    }

}
