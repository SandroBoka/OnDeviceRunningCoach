import Foundation

struct ParsedHealth {

    let export: Date
    let period: HealthPeriod
    let window: Range<Date>
    let workouts: [WorkoutDraft]
    let quality: HealthQuality

}

struct HealthSnapshot: Sendable {

    let report: HealthReport
    let workouts: [HealthWorkout]
    let days: [HealthDay]

}

enum HealthAggregation {
    private struct Key: Hashable {

        let sport: String
        let start: Date
        let end: Date

    }

    /// Keep the first equally complete record. In start order only the furthest
    /// previous end for a sport is needed to flag all members of an overlap.
    static func distinct(_ drafts: [WorkoutDraft], quality: inout HealthQuality) throws -> [WorkoutDraft] {
        var unique: [Key: WorkoutDraft] = [:]
        for draft in drafts {
            try Task.checkCancellation()
            let workout = draft.summary
            let key = Key(sport: workout.sport, start: workout.start, end: workout.end)
            if let existing = unique[key] {
                quality.duplicateWorkouts += 1
                if existing.summary.completeness >= workout.completeness { continue }
            }
            unique[key] = draft
        }
        var sorted = unique.values.sorted {
            let lhs = $0.summary
            let rhs = $1.summary
            return lhs.start == rhs.start ? lhs.id < rhs.id : lhs.start < rhs.start
        }
        var latestEnd: [String: Int] = [:]
        for i in sorted.indices {
            try Task.checkCancellation()
            let workout = sorted[i].summary
            if let previous = latestEnd[workout.sport] {
                let end = sorted[previous].summary.end
                if workout.start < end {
                    sorted[i].summary.overlap = true
                    sorted[previous].summary.overlap = true
                }
                if end >= workout.end { continue }
            }
            latestEnd[workout.sport] = i
        }
        quality.overlaps = sorted.filter { $0.summary.overlap }.count
        return sorted
    }

    private static func fill(_ draft: WorkoutDraft, using samples: SampleStore) throws -> HealthWorkout {
        var workout = draft.summary
        workout.priorSleep = try samples.sleepHours(day: HealthTime.day(workout.start), before: workout.start)
        guard let source = draft.source else { return workout }
        func values(_ metric: HealthMetric) throws -> (mean: Double, max: Double)? {
            try samples.fallback(metric, source: source, from: workout.start, to: workout.end)
        }
        if workout.averageHR == nil || workout.maximumHR == nil, let heart = try values(.heartRate) {
            if workout.averageHR == nil {
                workout.averageHR = heart.mean
                workout.derived.append(.meanHR)
            }
            if workout.maximumHR == nil {
                workout.maximumHR = heart.max
                workout.derived.append(.maxHR)
            }
        }
        if workout.running {
            if workout.speed == nil, let speed = try values(.speed) {
                workout.speed = speed.mean
                workout.derived.append(.speed)
            }
            if workout.power == nil, let power = try values(.power) {
                workout.power = power.mean
                workout.derived.append(.power)
            }
        }
        return workout
    }

    static func summarize(_ parsed: ParsedHealth, samples: SampleStore, progress: HealthProgressReporter)
        throws -> HealthSnapshot
    {
        var quality = parsed.quality
        try progress.update(.workouts, 0, counts: quality)
        try samples.mergeSleep()
        let drafts = try distinct(parsed.workouts, quality: &quality)
        var workouts: [HealthWorkout] = []
        var counts: [Date: Int] = [:]
        var sports: [String: Int] = [:]
        var timedDistance = 0.0
        var timedSeconds = 0.0
        var timedRuns = 0
        var totalDistance = 0.0
        var coveredDistance = 0
        var coveredHR = 0
        var coveredSleep = 0

        for draft in drafts {
            try Task.checkCancellation()
            let workout = try fill(draft, using: samples)
            workouts.append(workout)
            sports[workout.sport, default: 0] += 1
            counts[HealthTime.day(workout.start), default: 0] += 1
            try progress.update(.workouts, Double(workouts.count) / Double(drafts.count))
            guard workout.running else { continue }
            if workout.priorSleep != nil { coveredSleep += 1 }
            if workout.averageHR != nil { coveredHR += 1 }
            if !workout.overlap, let km = workout.distance, km > 0 {
                coveredDistance += 1
                totalDistance += km
                if let seconds = workout.active {
                    timedRuns += 1
                    timedDistance += km
                    timedSeconds += seconds
                }
            }
        }

        let first = parsed.window.lowerBound
        let stop = parsed.window.upperBound
        let length = stop.timeIntervalSince(first)
        var days: [HealthDay] = []
        var date = first
        while date < stop {
            try progress.update(.days, date.timeIntervalSince(first) / length)
            var day = try samples.daily(date)
            day.workoutCount = counts[date, default: 0]
            if !day.multipleSources.isEmpty { quality.multipleSourceDays += 1 }
            for metric in day.values.keys { quality.coverage[metric, default: 0] += 1 }
            days.append(day)
            date = HealthTime.advance(date, days: 1)
        }
        guard !workouts.isEmpty || !quality.coverage.isEmpty else { throw HealthFailure.empty }
        let runs = sports["Running", default: 0]
        let report = HealthReport(
            period: parsed.period, exportDate: parsed.export, importedAt: Date(),
            firstDay: first, lastDay: HealthTime.advance(stop, days: -1),
            timeZone: HealthTime.zone.identifier,
            days: days.count, workoutCount: workouts.count, sports: sports,
            runsWithHR: coveredHR, runsWithDistance: coveredDistance, runsWithSleep: coveredSleep,
            timedRuns: timedRuns,
            runningDistance: runs > 0 && runs == coveredDistance ? totalDistance : nil,
            runningPace: timedDistance > 0 ? timedSeconds / timedDistance : nil,
            quality: quality)
        return HealthSnapshot(report: report, workouts: workouts, days: days)
    }
}
