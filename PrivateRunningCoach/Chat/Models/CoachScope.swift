import Foundation

struct CoachLimit: Error, Sendable {

    let message: String

    init(_ message: String = CoachEnglish.clarify) {
        self.message = message
    }

}

/// Only a successful, single-scope question may supply missing information to the next turn.
struct CoachContext: Sendable {

    let question: String
    let scope: CoachScope
    let revision: UUID

}

struct CoachScope: Sendable {

    let route: CoachRoute
    let text: String
    var exact: [DateComponents] = []
    var futureDays: Int?
    var sport: String?

    static func follows(_ text: String) -> Bool {
        text.mentions(
            #"^(?:and |what about|how about|how did (?:it|that)|was (?:it|that)|did (?:it|that))|\b(that (?:same )?(?:run|period|week)|same period|its (?:pace|power|duration|distance|pulse|heart rate))\b"#
        )
    }

    static func resolve(_ question: String, previous: Self?) throws -> [Self] {
        let original = question.coachText
        let text = CoachEnglish.positiveText(original)
        let excluded = Set(CoachEnglish.fields(original)).subtracting(CoachEnglish.fields(text))

        if text.mentions(#"\b(?:that (?:same )?run|its (?:pace|power|duration|distance|pulse|heart rate))\b"#)
            && previous?.route.intent != .lastRun && !text.mentions(CoachEnglish.latest)
        {
            throw CoachLimit("Which run should I use? You can start with your latest run.")
        }

        if text.mentions(#"\b(?:indoor|outdoor|treadmill|outside|indoors|outdoors|on a track|trail runs?)\b"#)
        {
            throw CoachLimit(
                "I can’t filter by environment. Comparisons pool indoor, outdoor and unlabelled runs.")
        }

        if text.mentions(
            #"\b(?:swim\w*|walk(?:ed|ing|s)?(?! (?:and|/|\+) run|/run)|hikes?|hiking|yoga|skiing|rowing|tennis|soccer|elliptical|pilates|skating|dance|row(?:ing)?|football|strength training|basketball)\b"#
        ) {
            throw CoachLimit("I can show all sports or filter running and cycling. Which would you like?")
        }

        if text.replacingPattern(#"most recently"#)
            .mentions(
                #"\b(?:tomorrow|last night|recently|day before|earlier today|this morning|last evening|tonight|fortnight|weekend|ytd|last season|since|ago|earlier this year|this year|last \w+ runs|last \d+ runs|next month|(?:last|this|on) (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday))\b|[0-9]/[0-9]|(?:-|\.)\d+ (?:day|week|month)"#
            )
        {
            throw CoachLimit("Which exact date or historical period should I use?")
        }

        if text.mentions(CoachEnglish.plan) {

            guard excluded.isEmpty, text.mentions(#"\b(my|me|mine|personalized|tailored|history)\b"#) else {
                throw CoachLimit("Do you want a summary of your training history?")
            }

            return [try plan(text)]
        }

        let pieces =
            text.replacingPattern(
                #"(?:\s+(?:and|versus|vs|with|then|also)\s+|[?;]\s*)(?=(?:how |what |show |give |compare |tell |review |analy[sz]e |(?:for )?(?:last|this|previous|current) (?:week|month)|(?:for )?yesterday|(?:for )?today|(?:over |in )?(?:the )?(?:past|last) \w+ (?:days|weeks|months)))"#,
                with: "\n"
            )
            .components(separatedBy: "\n")
        var clauses = pieces
        if clauses.count == 1, text.contains(" and "),
            CoachEnglish.periods(text).count > 1 || text.mentions(#"\d{4}-\d+-\d+ and (?:on )?\d{4}-\d+-\d+"#)
        {
            clauses = text.components(separatedBy: " and ")
        }

        guard clauses.count <= 2 else { throw CoachLimit("Please ask about at most two analyses at a time.") }

        var scopes: [Self] = []
        for clause in clauses {
            let independent =
                clause.mentions(CoachEnglish.running)
                || clause.mentions(#"^(?:analy[sz]e|review|compare|give me|show my|what was my) "#)
            let carry = scopes.isEmpty ? previous : independent ? nil : scopes.last
            var scope = try parse(clause, previous: carry)

            if !excluded.isEmpty && scope.route.metrics.isEmpty {
                let defaults: [RouteMetric] =
                    switch scope.route.intent {
                    case .lastRun: [.distance, .duration, .pace, .hr]
                    case .compareRun: [.pace, .hr]
                    case .runStats, .runTrend: [.pace, .distance]
                    default: []
                    }
                let allowed = defaults.filter { !excluded.contains($0) }

                guard !allowed.isEmpty else { throw CoachLimit() }

                scope = Self(
                    route: CoachRoute(scope.route.intent, scope.route.period, allowed),
                    text: scope.text, exact: scope.exact, sport: scope.sport)
            }

            if let first = scopes.first, scope.route.intent == first.route.intent,
                scope.route.period == first.route.period, scope.sport == first.sport,
                scope.exact == first.exact
            {
                let metrics =
                    first.route.metrics + scope.route.metrics.filter { !first.route.metrics.contains($0) }
                let merged = Self(
                    route: CoachRoute(first.route.intent, first.route.period, metrics), text: text,
                    exact: first.exact, sport: first.sport)
                scopes = [merged]
            } else {
                scopes.append(scope)
            }
        }
        return scopes
    }

    private static func plan(_ text: String) throws -> Self {
        var history = text
        var future: Int?
        for match in text.captures(CoachEnglish.span) {
            let phrase = NSRegularExpression.escapedPattern(for: match[0])

            if text.mentions(#"(?:last|past|previous|using|history of|based on|from) "# + phrase)
                || text.contains(match[0] + " of")
            {
                continue
            }

            guard future == nil, let length = CoachEnglish.integer(match[1]), (1...3650).contains(length),
                ["day", "week"].contains(match[2])
            else {
                throw CoachLimit("Please give the future plan length in days or weeks.")
            }

            future = length * (match[2] == "week" ? 7 : 1)
            history = history.replacingOccurrences(of: match[0], with: "")
        }
        let periods = CoachEnglish.periods(history)

        guard periods.count <= 1 else { throw CoachLimit("Which single historical period should I use?") }

        return Self(
            route: CoachRoute(.plan, periods.first ?? "history"), text: text,
            exact: try explicitDates(history), futureDays: future)
    }

    private static func parse(_ text: String, previous: Self?) throws -> Self {
        var fields = CoachEnglish.fields(text)
        var periods = CoachEnglish.periods(text)
        var dates = try explicitDates(text)
        let latest = text.mentions(CoachEnglish.latest)
        let run = text.mentions(CoachEnglish.running)
        let comparing = text.mentions(CoachEnglish.comparison)
        var sport: String?
        let intent: AnalysisIntent
        if text.mentions(CoachEnglish.five) {
            intent = .fiveK
            if !text.contains("pace") && text.mentions(#"\b(times?|took|quickest|fastest|duration)\b"#) {
                fields.removeAll { $0 == .pace }
                if !fields.contains(.duration) { fields.append(.duration) }
            }
            if text.mentions(#"\b(?:across|over|in) (?:the |my )?(?:full|whole) (?:history|import)\b"#) {
                periods = ["history"]
            }
        } else if fields.contains(.combined) {
            intent = .daily
        } else if fields.contains(.cycling) || text.mentions(#"\b(workouts?|activities|sports?|sessions?)\b"#)
        {
            intent = .activity
            if fields.contains(.cycling) {
                sport = "Cycling"
            } else if text.mentions(#"\brunning (workouts?|sessions?)\b"#) {
                sport = "Running"
            }
        } else if fields.contains(.sleep) && run && !latest && !text.contains("before that run") {
            intent = .sleepVsRun
        } else if (latest && run || previous?.route.intent == .lastRun) && comparing {
            intent = .compareRun
            if !run, fields.isEmpty, let previous {
                fields = previous.route.metrics.filter { [.hr, .pace, .power].contains($0) }
            }
        } else if run && latest
            || text.mentions(#"\b(that|same) run\b"#) && previous?.route.intent == .lastRun
        {
            intent = .lastRun
        } else if run && !dates.isEmpty && text.mentions(#"\b(?:my|the|that) run (?:on|from)\b"#) {
            intent = .lastRun
        } else if run && text.mentions(CoachEnglish.change) {
            intent = .runTrend
        } else if run || text.contains("mileage") {
            intent = .runStats
        } else if !fields.isEmpty && Set(fields).isSubset(of: RouteMetric.daily) {
            intent = .daily
        } else if let previous {

            guard !fields.isEmpty || !periods.isEmpty || !dates.isEmpty else { throw CoachLimit() }

            intent = previous.route.intent
            sport = previous.sport
            if fields.isEmpty {
                fields = previous.route.metrics
            }
        } else {
            throw CoachLimit()
        }

        if periods.isEmpty && dates.isEmpty, let previous,
            intent == previous.route.intent
                || text.contains("same period")
                || intent == .compareRun && previous.route.intent == .lastRun
                    && previous.route.period != "latest"
        {
            dates = previous.exact
            periods = dates.isEmpty ? [previous.route.period] : []
        }

        guard periods.count <= 1, dates.isEmpty || periods.isEmpty else {
            throw CoachLimit("Which date or period applies to each measurement?")
        }

        if !latest && dates.isEmpty && periods.isEmpty
            && text.mentions(
                #"\b(last|past|previous|over|during|for) (?:the )?\w+ (?:days?|weeks?|months?|years?)\b"#)
        {
            throw CoachLimit("Please give a valid number of days, weeks or months.")
        }

        if text.contains("that run") && previous == nil { throw CoachLimit() }

        let mostRecent = intent == .lastRun || latest && [.activity, .daily].contains(intent)
        let period = periods.first ?? (mostRecent && dates.isEmpty ? "latest" : "history")
        let instruction =
            previous.map { prior in
                CoachEnglish.fields(text).isEmpty && intent == prior.route.intent ? prior.text : text
            } ?? text
        return Self(route: CoachRoute(intent, period, fields), text: instruction, exact: dates, sport: sport)
    }

    private static func explicitDates(_ text: String) throws -> [DateComponents] {
        let months = "january february march april may june july august september october november december"
            .components(separatedBy: " ")
        let names = months.joined(separator: "|")
        let pattern =
            #"\b(?:\d{4}-\d{1,2}-\d{1,2}|(?:"# + names + #") \d{1,2},? \d{4}|\d{1,2} (?:"# + names
            + #") \d{4})\b"#
        let matches = text.captures(pattern)
        let remainder = text.replacingPattern(pattern)

        guard matches.count <= 2,
            !remainder.mentions(#"\b(?:\d{4}-\d|\d{4}\b(?! (?:days|weeks|months))|"# + names + #")\b"#)
        else {
            throw CoachLimit("Please give exact dates as YYYY-MM-DD.")
        }

        if matches.count == 2 && !text.mentions(#"\b(?:to|through|until|between)\b|–"#) {
            throw CoachLimit("Please specify a date range using ‘from’ and ‘to’.")
        }

        return try matches.map { match in
            let parts = match[0].replacingOccurrences(of: ",", with: "")
                .components(separatedBy: CharacterSet(charactersIn: "- "))
            let iso = parts[0].count == 4
            let month =
                iso
                ? Int(parts[1]) : months.firstIndex(of: parts[Int(parts[0]) == nil ? 0 : 1]).map { $0 + 1 }
            let day = Int(parts[iso ? 2 : Int(parts[0]) == nil ? 1 : 0])
            let date = DateComponents(year: Int(parts[iso ? 0 : 2]), month: month, day: day)

            guard date.isValidDate(in: HealthTime.calendar) else {
                throw CoachLimit("Please check the calendar date.")
            }

            return date
        }
    }

}
