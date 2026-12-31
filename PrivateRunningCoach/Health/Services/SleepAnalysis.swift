import Foundation

extension AnalysisCalculation {

    func sleepComparison(_ runs: [HealthWorkout], into result: inout AnalysisResult) throws {
        result.method =
            "Largest same-indoor group within ±15% of a centre distance, earliest centre on ties. First matching run per date. At or above median preceding sleep minus below, using group medians."
        result.limitations.append(
            "Descriptive and observational only. This comparison cannot establish cause.")
        let eligible = runs.filter { !$0.overlap && $0.timedPace != nil && $0.observed(.priorSleep) != nil }
        let cohort = try comparableDays(eligible)
        var selection = AnalysisGroup(
            role: .cohort, recorded: runs.count, eligible: eligible.count,
            excluded: runs.count - eligible.count,
            comparableDays: cohort.count)
        let split = median(cohort.compactMap(\.priorSleep))
        selection.facts = [AnalysisFact(.priorSleep, .split, split)]
        result.groups = [selection]

        guard let split else {
            result.unavailable("No non-overlapping timed runs with preceding sleep.")
            return
        }

        let lower = cohort.filter { $0.priorSleep! < split }
        let upper = cohort.filter { $0.priorSleep! >= split }
        let enough = min(lower.count, upper.count) >= 3
        var below = AnalysisGroup(role: .below, recorded: lower.count)
        var above = AnalysisGroup(role: .atOrAbove, recorded: upper.count)
        for metric in result.metrics {
            let a = lower.compactMap { $0.observed(metric) }
            let b = upper.compactMap { $0.observed(metric) }
            let publish = min(a.count, b.count) >= 3
            let reason = "Requires three usable dates on each side."
            below.facts.append(
                AnalysisFact(metric, .median, publish ? median(a) : nil, observed: a.count, missing: reason))
            above.facts.append(
                AnalysisFact(metric, .median, publish ? median(b) : nil, observed: b.count, missing: reason))
        }
        result.groups += [below, above]
        for run in cohort {
            try Task.checkCancellation()
            result.evidence.append(event(run, .comparableRun, metrics: result.metrics))
        }

        guard enough else {
            result.unavailable(
                "At least three comparable dates are required in each group.", status: .insufficient)
            return
        }

        let metrics = result.metrics.filter { below.fact($0)?.value != nil }
        result.groups.append(difference(from: below, to: above, metrics: metrics, roundedPace: true))
    }

    /// Evaluate every centre in O(n log n). As distance increases both bounds move right.
    /// Count distinct local dates in the moving interval, then replay only the winning interval in start order.
    private func comparableDays(_ runs: [HealthWorkout]) throws -> [HealthWorkout] {
        let localDays = runs.map { dates.calendar.startOfDay(for: $0.start) }
        var best = 0
        var winner = Int.max
        for category in [nil, false, true] as [Bool?] {
            let indices = runs.indices.filter { runs[$0].indoor == category }
                .sorted { runs[$0].knownKM! < runs[$1].knownKM! }
            var counts: [Date: Int] = [:]
            var left = 0
            var right = 0
            for centre in indices {
                try Task.checkCancellation()
                let bounds = runs[centre].comparableDistance!
                while right < indices.count, runs[indices[right]].knownKM! <= bounds.upperBound {
                    counts[localDays[indices[right]], default: 0] += 1
                    right += 1
                }
                while left < right, runs[indices[left]].knownKM! < bounds.lowerBound {
                    let day = localDays[indices[left]]
                    counts[day]! -= 1
                    if counts[day] == 0 { counts.removeValue(forKey: day) }
                    left += 1
                }
                if counts.count > best || (counts.count == best && centre < winner) {
                    best = counts.count
                    winner = centre
                }
            }
        }

        guard winner != Int.max else { return [] }

        let centre = runs[winner]
        let bounds = centre.comparableDistance!
        var seen = Set<Date>()
        return runs.indices.compactMap { index in
            let run = runs[index]

            guard run.indoor == centre.indoor, bounds.contains(run.knownKM!),
                seen.insert(localDays[index]).inserted
            else { return nil }

            return run
        }
    }

}
