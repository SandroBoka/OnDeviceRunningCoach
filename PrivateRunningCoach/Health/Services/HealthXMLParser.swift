import Foundation

/// Event-driven parsing, confined to the import worker. Unrecognized elements,
/// profile attributes, notes and route data are never copied into the result.
final class HealthXMLParser: NSObject, XMLParserDelegate {

    private enum Pass { case locateDate, measurements }

    private struct Source: Hashable {

        let name: String
        let model: String

    }

    private static let metricIdentifiers: [String: HealthMetric] = [
        "HKQuantityTypeIdentifierHeartRate": .heartRate,
        "HKQuantityTypeIdentifierRestingHeartRate": .resting,
        "HKQuantityTypeIdentifierHeartRateVariabilitySDNN": .hrv,
        "HKQuantityTypeIdentifierVO2Max": .oxygen,
        "HKQuantityTypeIdentifierStepCount": .steps,
        "HKQuantityTypeIdentifierActiveEnergyBurned": .energy,
        "HKQuantityTypeIdentifierDistanceWalkingRunning": .distance,
        "HKQuantityTypeIdentifierRunningSpeed": .speed,
        "HKQuantityTypeIdentifierRunningPower": .power,
        "HKCategoryTypeIdentifierSleepAnalysis": .sleep,
    ]

    private static let asleep: Set<String> = Set(
        ["Asleep", "AsleepUnspecified", "AsleepCore", "AsleepDeep", "AsleepREM"]
            .map {
                "HKCategoryValueSleepAnalysis" + $0
            }
    )
    private static let sports = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
    private let samples: SampleStore
    private let progress: HealthProgressReporter
    private let period: HealthPeriod
    private let directory: URL
    private var sources: [Source: Int] = [:]
    private var timestamps = AppleTimestamp()
    private var current: WorkoutDraft?
    private var depth = 0
    private var failure: Error?
    private var pass: Pass = .locateDate
    private var dateCount = 0
    private var export: Date?
    private var stop: Date?
    private var first: Date?
    private var cachedDay: Range<Date>?
    private var earliest: Date?
    private var quality = HealthQuality()
    private var workouts: [WorkoutDraft] = []

    init(samples: SampleStore, period: HealthPeriod, directory: URL, progress: HealthProgressReporter) {
        self.samples = samples
        self.period = period
        self.directory = directory
        self.progress = progress
    }

    func parse(_ file: URL) throws -> ParsedHealth {
        try progress.update(.parsing)
        // A normal export has its date in the header. If it comes later, locate it
        // before filtering any measurements so diagnostics are also order-independent.
        try read(file, pass: .locateDate)

        guard let export else { throw HealthFailure.exportDate }

        stop = HealthTime.day(export)
        if period != .all {
            first = try HealthTime.window(export: export, period: period, earliest: nil).lowerBound
        }
        try read(file, pass: .measurements)

        guard dateCount == 1 else { throw HealthFailure.exportDate }

        let window = try HealthTime.window(export: export, period: period, earliest: earliest)
        return ParsedHealth(
            export: export, period: period, window: window, workouts: workouts, quality: quality)
    }

    private func read(_ file: URL, pass: Pass) throws {
        self.pass = pass
        depth = 0

        guard let stream = InputStream(url: file) else { throw HealthFailure.unavailable }

        let parser = XMLParser(stream: stream)
        parser.delegate = self
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        let parsed = parser.parse()
        try Task.checkCancellation()

        if let failure { throw failure }

        if pass == .locateDate, export != nil { return }

        guard parsed, parser.parserError == nil, depth == 0 else { throw HealthFailure.malformed }

    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes a: [String: String]
    ) {
        do {
            try Task.checkCancellation()
            depth += 1

            guard depth <= 64, a.count <= 256 else { throw HealthFailure.limit }

            if depth == 1 {

                guard name == "HealthData" else { throw HealthFailure.unsupported }

            } else if depth == 2 {

                if pass == .locateDate {
                    if name == "ExportDate" {

                        guard let date = timestamps.parse(a["value"]) else { throw HealthFailure.exportDate }

                        export = date
                        parser.abortParsing()
                    }
                    return
                }

                switch name {
                case "ExportDate":
                    dateCount += 1

                    guard dateCount == 1 else { throw HealthFailure.exportDate }

                    return
                case "Workout":
                    quality.workouts += 1
                    current = try workout(a)
                case "Record":
                    quality.records += 1
                    try record(a)
                default: return
                }
                let count = quality.records + quality.workouts
                if count.isMultiple(of: 256) { try progress.update(.parsing, counts: quality) }
                if count.isMultiple(of: 50_000) { try HealthFiles.checkSpace(directory) }
            } else if depth == 3, current != nil {
                if name == "WorkoutStatistics" {
                    current?.addStatistics(a, quality: &quality)
                } else if name == "MetadataEntry", a["key"] == "HKIndoorWorkout" {
                    switch a["value"]?.lowercased() {
                    case "1", "true", "yes": current?.summary.indoor = true
                    case "0", "false", "no": current?.summary.indoor = false
                    default: break
                    }
                }
            }
        } catch {
            failure = error
            parser.abortParsing()
        }
    }

    func parser(
        _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
    ) {
        if depth == 2, name == "Workout", let current {
            earliest = min(earliest ?? current.summary.start, current.summary.start)
            workouts.append(current)
            self.current = nil
        }
        depth -= 1
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if Task.isCancelled { parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {

        if pass == .locateDate && export != nil { return }

        if failure == nil { failure = HealthFailure.malformed }
    }

    private func source(_ a: [String: String]) throws -> Int {
        let name = a["sourceName"] ?? ""
        var model = ""
        if let device = a["device"], let field = device.range(of: "model:") {
            model = String(device[field.upperBound...].prefix { $0 != "," && $0 != ">" })
        }

        guard name.utf8.count + model.utf8.count <= 4096 else { throw HealthFailure.limit }

        let key = Source(name: name, model: model)

        if let existing = sources[key] { return existing }

        guard sources.count < 4096 else { throw HealthFailure.limit }

        let id = sources.count + 1
        sources[key] = id
        return id
    }

    private func day(of date: Date) -> Date {

        if let cachedDay, cachedDay.contains(date) { return cachedDay.lowerBound }

        let day = HealthTime.day(date)
        cachedDay = day..<HealthTime.advance(day, days: 1)
        return day
    }

    private func record(_ a: [String: String]) throws {

        guard let metric = Self.metricIdentifiers[a["type"] ?? ""] else {
            quality.unsupportedRecords += 1
            return
        }

        guard let start = timestamps.parse(a["startDate"]) else {
            quality.invalidDates += 1
            return
        }

        var end = start
        var value = 0.0
        if metric == .sleep {

            guard Self.asleep.contains(a["value"] ?? "") else {
                quality.ignoredSleep += 1
                return
            }

            guard let finish = timestamps.parse(a["endDate"]), finish > start else {
                quality.invalidDates += 1
                return
            }

            end = finish

            if let first, end <= HealthTime.advance(HealthTime.noon(first), days: -1) {
                quality.outsidePeriod += 1
                return
            }

        } else {

            if let first, start < first {
                quality.outsidePeriod += 1
                return
            }

        }

        if let stop, start >= stop {
            quality.outsidePeriod += 1
            return
        }

        if metric != .sleep {

            guard
                let number = HealthUnit.metric(metric)
                    .convert(a["value"], a["unit"], quality: &quality, allowZero: metric.additive)
            else { return }

            value = number
            if metric.additive { end = timestamps.parse(a["endDate"]) ?? start }
        }
        earliest = min(earliest ?? start, start)
        let inserted = try samples.add(
            metric: metric, day: day(of: start), source: source(a),
            start: start, end: end, value: value)
        if !inserted { quality.duplicateSamples += 1 }
    }

    private func workout(_ a: [String: String]) throws -> WorkoutDraft? {

        guard let start = timestamps.parse(a["startDate"]), let end = timestamps.parse(a["endDate"]),
            start < end, let stop, end <= stop
        else {
            quality.invalidWorkouts += 1
            return nil
        }

        if let first, start < first {
            quality.outsidePeriod += 1
            return nil
        }

        guard workouts.count < 100_000 else { throw HealthFailure.limit }

        let rawSport = a["workoutActivityType"] ?? ""
        let prefix = "HKWorkoutActivityType"
        let sport = rawSport.hasPrefix(prefix) ? String(rawSport.dropFirst(prefix.count)) : rawSport
        let valid =
            (1...60).contains(sport.utf8.count) && sport.unicodeScalars.allSatisfy(Self.sports.contains)
        var summary = HealthWorkout(
            id: quality.workouts, sport: valid ? sport : "Other", start: start, end: end)
        if let duration = a["duration"] {
            let seconds = HealthUnit.duration.convert(duration, a["durationUnit"], quality: &quality)
            if let seconds, seconds <= summary.elapsed + 2 {
                summary.active = seconds
            } else {
                summary.invalidDuration = true
                quality.invalidDurations += 1
            }
        }
        if let distance = a["totalDistance"] {
            summary.distance = HealthUnit.metric(.distance)
                .convert(distance, a["totalDistanceUnit"], quality: &quality)
        }
        if let energy = a["totalEnergyBurned"] {
            summary.energy = HealthUnit.metric(.energy)
                .convert(energy, a["totalEnergyBurnedUnit"], quality: &quality, allowZero: true)
        }
        // Group anonymous daily sources by device model, but never assume that
        // an anonymous workout and an anonymous sample belong together.
        let name = a["sourceName"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let match = name?.isEmpty == false ? try source(a) : nil
        return WorkoutDraft(summary: summary, source: match)
    }

}
