import Foundation

struct CoachDecision: Sendable {

    enum Path: String, Codable, Sendable { case boundary, rule, model }

    let path: Path
    var scopes: [CoachScope] = []
    var reason: String?
    var usage: CoachUsage?

    var routes: [CoachRoute] { scopes.map(\.route) }

    static func boundary(_ intent: AnalysisIntent) -> Self {
        Self(path: .boundary, scopes: [CoachScope(route: CoachRoute(intent), text: "")])
    }

}

struct CoachRouter: Sendable {

    private struct Rule: Decodable, Sendable {

        let pattern: String
        let intent: AnalysisIntent
        let period: String
        let metrics: [RouteMetric]

        func match(_ question: String) -> CoachRoute? {

            guard let found = question.captures(pattern).first, found[0] == question else { return nil }

            let label = period == "*" ? CoachEnglish.periods(found[1]).first : period
            return label.map { CoachRoute(intent, $0, metrics) }
        }

    }

    private static let rules: [Rule] =
        (try? JSONDecoder()
            .decode(
                [Rule].self, from: CoachResources.data("rule_patterns", "json"))) ?? []

    let engine: any InferenceEngine

    func route(
        _ question: String, previous: CoachContext?, settings: GenerationSettings
    ) async throws -> CoachDecision {
        try Task.checkCancellation()

        guard question.utf8.count <= 4096 else {
            return CoachDecision(path: .boundary, reason: "Please shorten your question.")
        }

        let text = question.coachText

        if let stop = CoachEnglish.noRead(text) { return .boundary(stop) }

        let follows = CoachScope.follows(text)
        let explicitSubject = text.mentions(CoachEnglish.running) || !CoachEnglish.fields(text).isEmpty
        let selfContained =
            explicitSubject && (text.mentions(CoachEnglish.latest) || !CoachEnglish.periods(text).isEmpty)
            && !text.mentions(#"\b(?:that|same|it|its)\b"#)
        let prior = follows && !selfContained ? previous : nil

        if prior == nil,
            text.mentions(
                #"^(?:how did it compare|what about that|and for |how about it)|\b(?:that same run|same period|that run|that one|the one before)\b"#
            )
        {
            return .boundary(.clarification)
        }

        let scopes: [CoachScope]
        do {
            scopes = try CoachScope.resolve(text, previous: prior?.scope)
        } catch let error as CoachLimit {

            if error.message != CoachEnglish.clarify {
                return CoachDecision(path: .boundary, reason: error.message)
            }

            return .boundary(.clarification)
        }

        guard !scopes.isEmpty, scopes.count <= 2, scopes.allSatisfy({ $0.route.valid }) else {
            return CoachDecision(
                path: .boundary, reason: "Please specify a supported metric and time period.")
        }

        if matchesRule(text, scopes: scopes, followUp: prior != nil) {
            return CoachDecision(path: .rule, scopes: scopes)
        }

        var decision = CoachDecision(path: .model)
        do {
            let request = try CoachResources.classifier(
                question, previous: prior?.question, settings: settings)
            let output = try await engine.buffered(request)
            decision.usage = output.usage

            guard output.finish == .end else { throw CoachError.decode }

            var routes = try CoachRoute.decode(output.text)

            guard scopes.count == routes.count else { throw CoachLimit() }

            for scope in scopes {

                guard let index = routes.firstIndex(where: { agrees($0, with: scope.route) }) else {
                    throw CoachLimit()
                }

                routes.remove(at: index)
            }
            decision.scopes = scopes
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            decision.reason =
                error is CoachLimit
                ? "I couldn’t confirm the requested scope. Which metric and time period should I use?"
                : "I couldn’t classify that question locally. Try a shorter, more specific question."
        }
        return decision
    }

    private func agrees(_ proposal: CoachRoute, with scope: CoachRoute) -> Bool {

        guard proposal.intent == scope.intent, proposal.period == scope.period else { return false }

        // A broad question always uses Swift's small default set. Never let a model add fields.
        return scope.metrics.isEmpty || Set(proposal.metrics) == Set(scope.metrics)
    }

    private func matchesRule(_ text: String, scopes: [CoachScope], followUp: Bool) -> Bool {

        guard let scope = scopes.first else { return false }

        if followUp {
            return text.mentions(
                #"^(?:and |what about |how about |how did (?:it|that) compare|was (?:it|that) ).*$"#)
        }

        if scopes.count == 2 || !scope.exact.isEmpty { return true }

        for rule in Self.rules {

            if let route = rule.match(text) {
                return agrees(route, with: scope.route)
            }

        }

        // High-confidence constructions with explicit subjects. Ambiguous wording goes to Qwen.
        switch scope.route.intent {
        case .compareRun:
            return text.mentions(
                #"^(?:how|was|did|compare|is|does)\b.*\b(?:last|latest|most recent)\b.*\b(?:similar|compar\w*|than|against|earlier|previous)\b.*$"#
            )
        case .sleepVsRun:
            return text.mentions(
                #"^(?:in my records,? |based on my .+?,? )?(?:does|do|compare|how|did)\b.*\b(?:sleep|slept)\b.*$"#
            )
        case .plan:
            return text.mentions(#"^(?:please )?(?:create|build|design|make|plan|put together|use)\b.*$"#)
        case .lastRun:

            if text.mentions(
                #"^(?:give me|tell me|show|report) (?:my )?(?:heart rate|hr|pace|power|watts|distance|duration)(?: and (?:heart rate|hr|pace|power|watts|distance|duration))? (?:for|on|during) (?:the |my )?(?:run|jog) i (?:did|recorded|logged) most recently$"#
            ) {
                return true
            }

            return text.mentions(
                #"^(?:only |just |please )?(?:show|tell me|give me|how much|what (?:was|were)|analy[sz]e|review)\b.*\b(?:last|latest|most recent)\b.*(?:run|jog|running|runs|rate|pulse|pace).*$"#
            )
        case .fiveK: return text.mentions(#"^(?:have|which|what|compare)\b.*\b(?:5|five)[ -]?k.*$"#)
        case .runStats:
            return text.mentions(
                #"^(?:what (?:was|is) my total running distance|which run was my longest(?: .+)?)$"#)
        case .daily:
            return scope.route.metrics.count > 1
                || text.mentions(#"^show my (?:daily |combined )?.*trend .+$"#)
        default: return false
        }
    }

}
