import Foundation

extension CoachScope {

    var peak: Bool { text.mentions(#"\b(peak|maximum|max|highest)\b"#) }
    var average: Bool { text.mentions(#"\b(average|mean|avg)\b"#) }
    var mostRecent: Bool { route.period == "latest" || text.mentions(CoachEnglish.latest) }
    var measuredDays: Bool { text.mentions(#"\b(how many days|days (with|have)|coverage)\b"#) }

    func dailyOperation(_ metric: AnalysisMetric) -> FactOperation {
        let additive = metric.daily?.additive == true

        if average { return .mean }

        if text.contains("median") { return .median }

        if text.mentions(#"\b(lowest|min|minimum)\b"#) { return .minimum }

        if text.replacingPattern(#"vo[2₂] ?max"#).mentions(#"\b(max|maximum|highest|peak)\b"#) {
            return .maximum
        }

        if mostRecent || route.period == "today" || route.period == "yesterday" || exact.count == 1 {
            return .latest
        }

        return additive ? .subtotal : .median
    }

    private func history(now: Date) throws -> AnalysisPeriod {

        if let first = exact.first, let last = exact.last {

            guard let start = HealthTime.calendar.date(from: first),
                let end = HealthTime.calendar.date(from: last), start <= end
            else {
                throw CoachLimit("Please put the earlier date first.")
            }

            return .literal(first, last)
        }

        switch route.period {
        case "today": return .relativeDay(now, offset: 0)
        case "yesterday": return .relativeDay(now, offset: -1)
        case "history", "latest": return .whole
        case "this_week": return .thisWeek
        case "last_week": return .previousWeek
        case "this_month": return .thisMonth
        case "last_month": return .previousMonth
        default:

            guard let n = Int(route.period.dropLast()) else { throw CoachLimit() }

            let unit: AnalysisPeriod.Unit =
                route.period.hasSuffix("m")
                ? .months
                : route.period.hasSuffix("w") ? .weeks : .days
            return .rolling(n, unit)
        }
    }

    /// Reject unsupported operations before even requesting snapshot metadata.
    func request(now: Date) throws -> AnalysisRequest {

        guard route.valid, route.readsHealth else { throw CoachLimit() }

        let fields = Set(route.metrics)
        let intent = route.intent
        let peakPower = text.mentions(#"\b(peak|max|maximum|highest) (?:running )?(power|watts|wattage)\b"#)

        if peakPower || peak && fields == [.power] {
            throw CoachLimit("Peak running power is unavailable. The import stores per-run mean power only.")
        }

        if text.mentions(
            #"\b(?:percentile|variance|standard deviation|most often|frequency|per week|per month|per day|every day|day.by.day|week.by.week|by month)\b"#
        ) {
            throw CoachLimit(
                "That breakdown is unavailable. I can report summary statistics for one or two periods.")
        }

        if intent == .daily && text.mentions(CoachEnglish.change) {
            throw CoachLimit(
                "Daily trends are unavailable. I can report measured days or a period statistic.")
        }

        if intent == .daily && fields.count > 1
            && text.mentions(#"\b(track with|relat\w*|vary with|correlat\w*|affect\w*)\b"#)
        {
            throw CoachLimit(
                "I can’t compare unpaired daily measurements. Ask for each metric’s summary instead.")
        }

        if intent == .fiveK
            && (text.mentions(CoachEnglish.change)
                || text.mentions(CoachEnglish.comparison)
                    && text.mentions(
                        #"\b(?:other|past|prior|earlier|previous|last|yesterday|today|latest)\b"#))
        {
            throw CoachLimit(
                "I can report qualifying whole runs, fastest pace or shortest active time. A 5K trend or a specific run versus earlier times is unavailable."
            )
        }

        if intent != .daily && text.mentions(#"\b(?:lowest|min|minimum|slowest|shortest|least)\b"#)
            && intent != .fiveK
        {
            throw CoachLimit("Minimum values are unavailable for this workout analysis.")
        }

        if intent == .runStats && fields.contains(.power) && average {
            throw CoachLimit(
                "I can report the median of per-run mean power, but the arithmetic mean across runs is unavailable."
            )
        }

        if intent == .lastRun && text.contains("median") {
            throw CoachLimit("Within-run medians are unavailable for a single workout.")
        }

        if fields.contains(.duration) && intent != .lastRun && intent != .fiveK
            && (average || peak || text.contains("median"))
        {
            throw CoachLimit("Only total active time is available across workouts.")
        }

        if intent == .fiveK
            && (average || text.contains("median") || text.contains("elapsed") || text.contains("slowest"))
        {
            throw CoachLimit(
                "I can report the fastest pace or shortest active time for whole runs near 5 km.")
        }

        if fields.contains(.pace)
            && (text.contains("median") && intent != .sleepVsRun
                || peak || intent == .lastRun && text.contains("fastest"))
        {
            throw CoachLimit(
                "That pace statistic is unavailable. Recorded pace uses active time over distance.")
        }

        if intent == .runStats && fields.contains(.hr) && text.mentions(#"\btotal\b"#)
            && !fields.contains(.distance)
        {
            throw CoachLimit(
                "Total heart rate is unavailable. Ask for the mean or median of per-run averages.")
        }

        if fields.contains(.hr) && peak && intent != .lastRun {
            throw CoachLimit(
                "I can report peak heart rate for a single latest run, not for this comparison or period.")
        }

        if intent == .runStats && fields.contains(.distance) && (average || text.contains("median") || peak) {
            throw CoachLimit(
                "That distance statistic is unavailable. I can give a total or the longest run.")
        }

        if text.mentions(
            #"\b(miles?|mph|elevation|cadence|stride|altitude|gradient|humidity|weather|temperature|blood pressure|oxygen saturation|calorie deficit|zones?|lactate|recovery score|readiness|shoes?|splits?|speed|weight|body mass|blood glucose|heartbeats|stride length|incline|ascent|descent|vertical oscillation|ground contact|pace zones?|route length|temperature|music)\b"#
        ) {
            throw CoachLimit("That measurement or unit is unavailable in the current summaries.")
        }

        if intent == .daily && fields.count > 1 && (average || peak || text.contains("median"))
            && text.mentions(
                #"\b(?:and|,|plus) (?:my )?(?:total|average|mean|maximum|median|min|minimum|sum)\b"#)
        {
            throw CoachLimit("Please ask for one daily statistic at a time for this period.")
        }

        if intent == .daily && text.mentions(#"\b(total|sum)\b"#)
            && !fields.isSubset(of: [.steps, .combined, .energy])
        {
            throw CoachLimit(
                "Daily totals are available for steps, walking and running distance, and active energy.")
        }

        var metrics = Set<AnalysisMetric>()
        var aggregation: AnalysisAggregation?
        var selection = AnalysisRequest.Selection.standard
        for field in fields {
            switch field {
            case .distance: metrics.insert(.distance)
            case .pace: metrics.insert(.pace)
            case .power: metrics.insert(.power)
            case .duration: metrics.insert(text.contains("elapsed") ? .elapsed : .active)
            case .hr:
                if peak { metrics.insert(.maxHR) }
                if !peak || average { metrics.insert(.meanHR) }
                if intent == .runStats && average { aggregation = .mean }
            case .sleep: metrics.insert(intent == .daily ? .sleep : .priorSleep)
            case .resting: metrics.insert(.restingHR)
            case .hrv: metrics.insert(.hrvSDNN)
            case .vo2: metrics.insert(.vo2Max)
            case .steps: metrics.insert(.steps)
            case .energy: metrics.insert(.activeEnergy)
            case .combined: metrics.insert(.walkingRunningDistance)
            case .date, .count, .cycling: break
            }
        }
        switch intent {
        case .lastRun:
            if fields == [.date] { selection = .date }
            if fields.isEmpty { metrics = [.distance, .active, .pace, .meanHR] }
        case .compareRun:
            if fields.isEmpty { metrics = [.pace, .meanHR] }
        case .runStats:
            if fields == [.count] { selection = .count }
            if fields.isEmpty { metrics = [.pace, .distance] }
        case .runTrend:
            if fields.isEmpty { metrics = [.pace, .distance] }
        case .sleepVsRun:
            if fields == [.sleep] { metrics.insert(.pace) }
        case .activity:
            if mostRecent {
                selection = .latestActivity
                if fields.isEmpty && !text.contains("sport") || fields == [.cycling] {
                    metrics = [.active, .distance]
                }
            } else if metrics.isEmpty {
                selection = .count
                if !fields.contains(.count) {
                    selection = .standard
                    metrics = [.active]
                }
            }
        case .fiveK:
            metrics = []
            if fields == [.count] { selection = .count }
            if fields.contains(.duration) { selection = .shortestFiveK }
        default: break
        }
        let request = try AnalysisRequest(
            intent, history: history(now: now), metrics: metrics, sport: sport, aggregation: aggregation,
            planDays: futureDays, selection: selection)

        if let rejection = request.rejection { throw CoachLimit(rejection) }

        return request
    }

}
