import Foundation

struct AnalysisSpan: Codable, Sendable, Equatable {

    let first: String
    let last: String
    let days: Int
    let partial: Bool

}

struct AnalysisCoverage: Codable, Sendable, Equatable {

    let timeZone: String
    let anchor: String
    let requested: AnalysisSpan
    let actual: AnalysisSpan?

}

struct AnalysisDates: Sendable {

    let calendar: Calendar
    let requested: Range<Date>
    let actual: Range<Date>?
    let anchor: Date

    init(_ snapshot: AnalysisSnapshot, history: AnalysisPeriod) throws {

        guard let zone = TimeZone(identifier: snapshot.timeZone) else { throw AnalysisError.invalidDates }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 2
        let first = calendar.startOfDay(for: snapshot.firstDay)
        let anchor = calendar.startOfDay(for: snapshot.lastDay)

        guard first <= anchor, let end = calendar.date(byAdding: .day, value: 1, to: anchor) else {
            throw AnalysisError.invalidDates
        }

        let available = first..<end
        let range: Range<Date>
        switch history {
        case .whole:
            range = available
        case .rolling(let n, let unit):
            let component: Calendar.Component =
                switch unit {
                case .days: .day
                case .weeks: .weekOfYear
                case .months: .month
                }

            guard (1...36_525).contains(n),
                let start = calendar.date(byAdding: component, value: -n, to: end), start < end
            else { throw AnalysisError.invalidDates }

            range = start..<end
        case .thisWeek, .previousWeek, .thisMonth, .previousMonth:
            let week = history == .thisWeek || history == .previousWeek
            let component: Calendar.Component = week ? .weekOfYear : .month

            guard let start = calendar.dateInterval(of: component, for: anchor)?.start,
                let prior = calendar.date(byAdding: component, value: -1, to: start)
            else { throw AnalysisError.invalidDates }

            range = history == .thisWeek || history == .thisMonth ? start..<end : prior..<start
        case .relativeDay(let now, let offset):

            guard (-1...0).contains(offset),
                let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                let stop = calendar.date(byAdding: .day, value: 1, to: day)
            else { throw AnalysisError.invalidDates }

            range = day..<stop
        case .literal(let a, let b):

            guard a.isValidDate(in: calendar), b.isValidDate(in: calendar),
                let start = calendar.date(from: a), let last = calendar.date(from: b), start <= last,
                let stop = calendar.date(byAdding: .day, value: 1, to: last)
            else { throw AnalysisError.invalidDates }

            range = start..<stop
        case .custom(let a, let b):
            let start = calendar.startOfDay(for: a)
            let last = calendar.startOfDay(for: b)

            guard start <= last, available.contains(start), available.contains(last),
                let stop = calendar.date(byAdding: .day, value: 1, to: last)
            else { throw AnalysisError.invalidDates }

            range = start..<stop
        }
        self.calendar = calendar
        self.anchor = anchor
        requested = range
        actual = range.overlaps(available) ? range.clamped(to: available) : nil
    }

    var coverage: AnalysisCoverage {
        AnalysisCoverage(
            timeZone: calendar.timeZone.identifier, anchor: iso(anchor), requested: span(requested),
            actual: actual.map { span($0, partial: $0 != requested) })
    }

    func iso(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    func adding(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date)!
    }

    func length(_ range: Range<Date>) -> Int {
        calendar.dateComponents([.day], from: range.lowerBound, to: range.upperBound).day!
    }

    func span(_ range: Range<Date>, partial: Bool = false) -> AnalysisSpan {
        AnalysisSpan(
            first: iso(range.lowerBound), last: iso(adding(-1, to: range.upperBound)),
            days: length(range), partial: partial)
    }

    func final(_ days: Int, in range: Range<Date>) -> Range<Date> {
        max(range.lowerBound, adding(-days, to: range.upperBound))..<range.upperBound
    }

    func bins(_ range: Range<Date>, by aggregation: AnalysisAggregation) throws -> [(Range<Date>, Bool)] {
        let monthly = aggregation == .rollingMonths || aggregation == .calendarMonths
        let component: Calendar.Component = monthly ? .month : .weekOfYear
        var result: [(Range<Date>, Bool)] = []
        var right = range.upperBound
        while right > range.lowerBound {
            try Task.checkCancellation()
            let left: Date
            var partial = false
            if aggregation == .calendarMonths || aggregation == .calendarWeeks {
                let interval = calendar.dateInterval(of: component, for: adding(-1, to: right))!
                left = interval.start
                partial = interval.end > right
            } else {
                // Always offset from the same end so February clamping cannot shift March or January.
                left = calendar.date(byAdding: component, value: -result.count - 1, to: range.upperBound)!
            }
            result.append((max(left, range.lowerBound)..<right, partial || left < range.lowerBound))
            right = left
        }
        return result.reversed()
    }

}
