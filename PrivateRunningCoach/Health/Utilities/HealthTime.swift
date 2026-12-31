import Foundation

enum HealthTime {
    static let zone = TimeZone(identifier: "Europe/Zagreb")!
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }()

    static func day(_ date: Date) -> Date { calendar.startOfDay(for: date) }

    static func advance(_ date: Date, days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: date)!
    }

    static func noon(_ day: Date) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)!
    }

    static func window(export: Date, period: HealthPeriod, earliest: Date?) throws -> Range<Date> {
        let stop = day(export)
        let first =
            period == .all
            ? earliest.map(day)
            : calendar.date(byAdding: .month, value: -period.rawValue, to: stop)
        guard let first, first < stop else { throw HealthFailure.empty }
        guard calendar.dateComponents([.day], from: first, to: stop).day ?? .max <= 36_525 else {
            throw HealthFailure.limit
        }
        return first..<stop
    }

    static func pace(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0, seconds < Double(Int32.max) else { return "—" }
        let rounded = Int(seconds.rounded())
        return String(format: "%d:%02d/km", rounded / 60, rounded % 60)
    }
}
