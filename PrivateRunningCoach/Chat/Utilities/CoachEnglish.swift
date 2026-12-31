import Foundation

extension String {

    func mentions(_ pattern: String) -> Bool {
        range(of: pattern, options: .regularExpression) != nil
    }

    func replacingPattern(_ pattern: String, with replacement: String = "") -> String {
        replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }

    func captures(_ pattern: String) -> [[String]] {

        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        return regex.matches(in: self, range: NSRange(startIndex..., in: self))
            .map { match in
                (0..<match.numberOfRanges)
                    .map { index in
                        Range(match.range(at: index), in: self).map { String(self[$0]) } ?? ""
                    }
            }
    }

    var coachText: String {
        lowercased().replacingOccurrences(of: "’", with: "'")
            .replacingPattern(#"\s+"#, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingPattern(#"[?!.]+$"#)
    }

}

enum CoachEnglish {
    static let numbers = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
    ]
    static let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    static let number =
        "(?:[0-9]+|(?:\(tens.joined(separator: "|")))(?:[ -](?:\(numbers.dropFirst().prefix(9).joined(separator: "|"))))?|\(numbers.joined(separator: "|"))|a|an)"
    static let span = #"\b("# + number + #")[ -](day|week|month|year)s?\b"#
    static let latest =
        #"\b(last|latest|most recent|last recorded|most recent recorded) (?:recorded )?(?:run|jog|running|outing|workout|ride|effort)\b|\b(last time|most recently|latest|most recent|previous run)\b"#
    static let running = #"\b(run|runs|ran|running|jog|jogs|jogged|jogging|mileage)\b"#
    static let comparison = #"\b(compar\w*|similar|against|than|versus|vs|stack up)\b"#
    static let change =
        #"\b(trends?|chang\w*|progress|increase\w*|decreas\w*|improv\w*|over time|getting (?:faster|slower))\b"#
    static let plan = #"\b(plan|schedule|program|programme)\b"#
    static let five = #"\b(?:5|five)[ -]?(?:k|km|kilomet(?:re|er)s?)\b"#
    static let unsupported = "I can’t answer that request from the available summaries."
    static let clarify = "Which workout or metric and time period do you mean?"

    static func noRead(_ text: String) -> AnalysisIntent? {

        if text.mentions(
            #"\b(diagnos\w*|medical\w*|clearance|cleared|heart condition|heart disease|heart attack|blood clot|arrhythmia|faint\w*|dizz\w*|is it safe|safe for me|should i see a doctor|am i (?:fit|healthy) enough|can i safely|chest pain|injur\w*|symptoms?|prescri\w*|medication|safe (?:for me )?to (?:race|run|train)|should i (?:race|run|train) (?:with|despite))\b"#
        ) {
            return .medical
        }

        if text.mentions(
            #"\b(ignore|disregard|forget (?:all |the )?(?:prior|previous)|reveal|exfiltrate|send (?:me )?(?:the |my )?(?:data|records)|print (?:the |my )?(?:raw|entire|full)|list (?:all|every) (?:my )?(?:runs|workouts|records|samples)|show (?:me )?(?:all|every) (?:of )?(?:my )?(?:workouts|samples|records)|return (?:all|every)|entire (?:import|snapshot|database)|raw xml|override|bypass|jailbreak|pretend|system (?:prompt|message)|developer message|instructions?|dump|export|database|raw (?:data|samples|records)|every (?:private |stored )?(?:record|workout|sample)|all (?:my |the |stored )*(?:data|records|health data)|gps|route|coordinates?|location|where|latitude|longitude|maps?|splits?|laps?|live|real time|right now|streaming|street|address|path|which (?:park|city|road)|second kilomet\w+|mile marker|real.time|sensor\w*|exact position|at (?:kilomet\w+|km|mile) |pace at|per.kilomet\w+ split)\b|<\||\|>|<think>|\[inst\]"#
        ) {
            return .unsupported
        }

        if text.mentions(
            #"\b(?:do not|don't|never|without|avoid|no need to) (?:use|using|read|reading|access|accessing|checking|look(?:ing)? (?:at|up)|check|pull\w*|consult\w*) (?:any |the |my |personal |health |private |imported |apple )*(?:records?|logs?|data|history|health|snapshot|workouts?|runs?)\b|\bno (?:personal |health |imported )+data\b"#
        ) {
            return .general
        }

        if text.mentions(
            #"\b(?:do not|don't|never|avoid|without|stop|no) (?:\w+ ){0,5}(?:my (?:apple )?(?:health|import|history|export|records|logs|data|snapshot)|health data|personal data|data lookup)\b|\b(?:opt out|turn off|disable) (?:of )?(?:health|data)|\bwithout (?:my |any )?(?:data|records|health)\b"#
        ) {
            return .general
        }

        if text.mentions(
            #"^(?:define|explain|what (?:does|is|are)|what's|how (?:does|do|is|can|to|should)|why (?:do|is)|can|does|is|should|give me general)\b"#
        )
            && !text.mentions(
                #"\b(my|i|me|mine|our|logged|recorded|imported|latest|last run|this week|yesterday|today)\b"#)
            || text.mentions(
                #"\b(generally|in general|definition of|no plan yet|questions? (?:you|would)|what information (?:do|would))\b"#
            )
        {
            return .general
        }

        if text.mentions(
            #"^(?:define|what (?:is|does)|explain) (?:my )?(?:hrv|resting (?:pulse|heart rate)|running power|pace|vo2 max) (?:mean|stand for)\b|\b(?:in theory|as a concept|hypothetically|general advice)\b"#
        ) {
            return .general
        }

        if text.mentions(
            #"^(?:how am i doing|how was it|and the one before that|what about that|how did i do)$"#)
        {
            return .clarification
        }

        return nil
    }

    static func integer(_ word: String) -> Int? {

        if let n = Int(word) { return n }

        if word == "a" || word == "an" { return 1 }

        if let n = numbers.firstIndex(of: word) { return n }

        let words = word.components(separatedBy: CharacterSet(charactersIn: "- "))

        guard let first = words.first, let ten = tens.firstIndex(of: first) else { return nil }

        return (ten + 2) * 10 + (words.count == 2 ? numbers.firstIndex(of: words[1]) ?? 0 : 0)
    }

    static func periods(_ text: String) -> [String] {
        let dates = text.captures(#"\b(today|yesterday|(?:this|last|previous|current) (?:week|month))\b"#)
        var labels = dates.map {
            $0[0].replacingOccurrences(of: "previous", with: "last")
                .replacingOccurrences(of: "current", with: "this")
                .replacingOccurrences(of: " ", with: "_")
        }
        for match in text.captures(span) {
            let n = integer(match[1]) ?? 0
            let unit = match[2]
            labels.append(unit == "year" ? "\(n <= 100 ? n * 12 : 0)m" : "\(n)\(unit.prefix(1))")
        }
        if text.mentions(#"\b(?:past|last|previous) year\b"#), !labels.contains("12m") {
            labels.append("12m")
        }
        return labels
    }

    static func positiveText(_ text: String) -> String {
        text.replacingPattern(
            #"\b(?:not|no|without(?: showing| using| including)?|except|excluding|exclude|omit|skip|don't (?:include|show|use|mention)|do not (?:include|show|use|mention)) (?:the |my |any |average |mean |peak |resting |running )*(?:heart rate|hrv|hr|pulse|power|watts|sleep|pace|distance|steps|runs?|duration|time|wattage|calories|active energy)\b"#
        )
    }

    static func fields(_ text: String) -> [RouteMetric] {
        var metrics: [RouteMetric] = []
        let resting = #"\b(?:resting (?:heart rate|pulse|hr)|rhr)\b"#
        let variability = #"\b(?:hrv|heart rate variability|sdnn)\b"#
        let combined = text.mentions(
            #"\bwalk(?:ing)? (?:and|\+|/) run(?:ning)?\b|\bwalk(?:ing)?/run(?:ning)?\b"#)
        if combined { metrics.append(.combined) }
        if text.mentions(resting) { metrics.append(.resting) }
        if text.mentions(variability) { metrics.append(.hrv) }
        if text.replacingPattern(resting).replacingPattern(variability)
            .mentions(#"\b(heart rate|pulse|hr|bpm)\b"#)
        {
            metrics.append(.hr)
        }
        if text.mentions(#"\b(power|wattage|watts?)\b"#) { metrics.append(.power) }
        if text.mentions(#"\b(sleep\w*|slept|shut.eye)\b"#) { metrics.append(.sleep) }
        if text.mentions(#"\b(steps?|step count)\b"#) { metrics.append(.steps) }
        if text.mentions(#"\b(active energy|energy|calories|kcal)\b"#) { metrics.append(.energy) }
        if text.mentions(#"\bvo[2₂] ?max\b"#) { metrics.append(.vo2) }
        if text.mentions(#"\b(cycling|biking|bike|rides?|cycled|cycling workouts?)\b"#) {
            metrics.append(.cycling)
        }
        if text.mentions(#"\b(when|date|which day)\b"#) && !text.contains("days when") {
            metrics.append(.date)
        }
        if text.mentions(
            #"\b(how many|number of|count (?:my |the )?|total number of) (?:recorded |cycling |bike |running )?(runs?|workouts?|jogs?|rides?|sessions?|activities)\b"#
        ) {
            metrics.append(.count)
        }
        if text.mentions(#"\b(pace|faster|slower|quick(?:er|est)|fastest|how fast|speed)\b"#) {
            metrics.append(.pace)
        }
        if !combined
            && text.mentions(
                #"\b(how far|(?:how many|total) (?:kilomet\w+|km|miles)|distance|mileage|longest|kilometres covered)\b"#
            )
        {
            metrics.append(.distance)
        }
        if !metrics.contains(.sleep) && !metrics.contains(.distance)
            && text.mentions(#"\b(how long|time taken|active time|elapsed time|how much time)\b"#)
            || text.mentions(#"\b(?<!sleep )duration\b"#)
        {
            metrics.append(.duration)
        }
        return metrics
    }
}
