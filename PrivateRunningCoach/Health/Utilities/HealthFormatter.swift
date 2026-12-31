import Foundation

enum HealthFormatter {
    static func date(_ date: Date, time: Bool = false) -> String {
        let style = Date.FormatStyle(
            date: .abbreviated, time: time ? .shortened : .omitted,
            calendar: HealthTime.calendar, timeZone: HealthTime.zone)
        return date.formatted(style)
    }

    static func value(_ value: Double?, _ unit: String) -> String {

        guard let value else { return "—" }

        return value.formatted(.number.precision(.fractionLength(0...2))) + " " + unit
    }

    static func duration(_ seconds: Double?) -> String {

        guard let seconds else { return "—" }

        let total = Int(seconds.rounded())
        return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }

    static func coverage(_ count: Int, _ total: Int) -> String {
        total == 0 ? "—" : "\(count) of \(total)"
    }

    static func pace(_ seconds: Double?) -> String {

        guard let seconds, seconds.isFinite, seconds >= 0, seconds < Double(Int32.max) else { return "—" }

        let rounded = Int(seconds.rounded())
        return String(format: "%d:%02d/km", rounded / 60, rounded % 60)
    }
}
