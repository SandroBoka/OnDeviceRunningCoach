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

/// Cache the UTC date part, then apply the explicit offset. This avoids creating
/// a formatter (and computing Gregorian components) for every sample.
struct AppleTimestamp {

    private var midnights: [Int: TimeInterval] = [:]
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    mutating func parse(_ raw: String?) -> Date? {
        guard let raw, (20...40).contains(raw.utf8.count) else { return nil }
        let bytes = Array(raw.utf8)
        func integer(_ index: Int, _ count: Int) -> Int? {
            guard index + count <= bytes.count else { return nil }
            var value = 0
            for i in index..<(index + count) {
                guard (48...57).contains(bytes[i]) else { return nil }
                value = value * 10 + Int(bytes[i]) - 48
            }
            return value
        }
        guard bytes[4] == 45, bytes[7] == 45, bytes[10] == 32 || bytes[10] == 84,
            bytes[13] == 58, bytes[16] == 58,
            let year = integer(0, 4), (1900...2200).contains(year),
            let month = integer(5, 2), let day = integer(8, 2),
            let hour = integer(11, 2), hour < 24, let minute = integer(14, 2), minute < 60,
            let second = integer(17, 2), second < 60
        else { return nil }

        var cursor = 19
        var fraction = 0.0
        if bytes[cursor] == 46 {
            cursor += 1
            let start = cursor
            while cursor < bytes.count, (48...57).contains(bytes[cursor]) { cursor += 1 }
            let length = cursor - start
            guard (1...9).contains(length), let value = integer(start, length) else { return nil }
            fraction = Double(value) / pow(10, Double(length))
        }
        if cursor < bytes.count && bytes[cursor] == 32 { cursor += 1 }
        guard cursor < bytes.count else { return nil }
        var offset = 0
        if bytes[cursor] == 90 && cursor + 1 == bytes.count {
            offset = 0
        } else {
            let sign = bytes[cursor]
            guard sign == 43 || sign == 45, let h = integer(cursor + 1, 2), h <= 14 else { return nil }
            cursor += 3
            if cursor < bytes.count, bytes[cursor] == 58 { cursor += 1 }
            guard cursor + 2 == bytes.count, let m = integer(cursor, 2), m < 60, h < 14 || m == 0 else {
                return nil
            }
            offset = (h * 3600 + m * 60) * (sign == 45 ? -1 : 1)
        }
        let key = year * 10000 + month * 100 + day
        if midnights[key] == nil {
            let parts = DateComponents(year: year, month: month, day: day)
            guard parts.isValidDate(in: Self.utc), let midnight = Self.utc.date(from: parts) else {
                return nil
            }
            midnights[key] = midnight.timeIntervalSince1970
        }
        let time = hour * 3600 + minute * 60 + second - offset
        return Date(timeIntervalSince1970: midnights[key]! + Double(time) + fraction)
    }

}
