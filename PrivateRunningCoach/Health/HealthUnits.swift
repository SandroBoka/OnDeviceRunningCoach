import Foundation

enum HealthUnit {
    case metric(HealthMetric)
    case duration

    private static let relativeOxygen: Set<String> = [
        "ml/kg/min", "ml/min/kg", "ml/kg*min", "ml/min*kg", "ml/(kg*min)", "ml/(min*kg)",
        "ml*kg^-1*min^-1", "ml*min^-1*kg^-1", "ml*kg-1*min-1", "ml*min-1*kg-1",
        "mlkg-1min-1", "mlmin-1kg-1", "ml/(kgmin)", "ml/(minkg)",
    ]

    private var name: String {
        switch self {
        case .duration: "Active duration"
        case .metric(let metric): metric.title
        }
    }

    private func factor(_ unit: String) -> Double? {
        switch self {
        case .duration:
            return [
                "sec": 1, "s": 1, "min": 60, "hr": 3600, "h": 3600, "seconds": 1, "minutes": 60,
                "hours": 3600,
            ][unit]
        case .metric(.heartRate), .metric(.resting):
            return ["count/min": 1, "bpm": 1, "/min": 1, "count/s": 60, "beats/min": 1][unit]
        case .metric(.hrv):
            return ["ms": 1, "s": 1000, "sec": 1000][unit]
        case .metric(.oxygen):
            let normalized = unit.precomposedStringWithCompatibilityMapping
                .replacingOccurrences(of: "−", with: "-")
                .replacingOccurrences(of: "⁄", with: "/")
                .map { "·⋅∙×•".contains($0) ? Character("*") : $0 }
            return Self.relativeOxygen.contains(String(normalized)) ? 1 : nil
        case .metric(.steps): return unit == "count" ? 1 : nil
        case .metric(.energy):
            return ["kcal": 1, "cal": 0.001, "kj": 1.0 / 4.184, "j": 1.0 / 4184][unit]
        case .metric(.distance):
            return [
                "m": 0.001, "km": 1, "mi": 1.609344, "mile": 1.609344, "miles": 1.609344, "ft": 0.0003048,
                "yd": 0.0009144,
            ][unit]
        case .metric(.speed):
            return ["m/s": 3.6, "km/hr": 1, "km/h": 1, "mi/hr": 1.609344, "mi/h": 1.609344, "mph": 1.609344][
                unit]
        case .metric(.power): return ["w": 1, "kw": 1000][unit]
        case .metric(.sleep): return nil
        }
    }

    func convert(_ text: String?, _ unit: String?, quality: inout HealthQuality, allowZero: Bool = false)
        -> Double?
    {
        let oxygen: Bool
        if case .metric(.oxygen) = self { oxygen = true } else { oxygen = false }
        let key = (unit?.utf8.count ?? 0) <= 128 ? (unit ?? "").lowercased().filter { !$0.isWhitespace } : ""
        guard let factor = factor(key) else {
            // Diagnostics use a fixed metric label, never an arbitrary string from the file.
            quality.unsupportedUnits[name, default: 0] += 1
            if oxygen { quality.oxygenUnsupported += 1 }
            return nil
        }
        guard let text, text.utf8.count <= 64, let number = Double(text),
            (number * factor).isFinite, number * factor > 0 || (allowZero && number == 0)
        else {
            quality.invalidValues += 1
            if oxygen { quality.oxygenInvalid += 1 }
            return nil
        }
        if oxygen { quality.oxygenProcessed += 1 }
        return number * factor
    }
}

struct WorkoutDraft {

    var summary: HealthWorkout
    let source: Int?

    private var distanceType: String {
        let suffix =
            switch summary.sport {
            case "Running", "Walking", "Hiking": "WalkingRunning"
            case "WheelchairWalkPace", "WheelchairRunPace": "Wheelchair"
            case "DownhillSkiing", "Snowboarding": "DownhillSnowSports"
            case "CrossCountrySkiing": "CrossCountrySkiing"
            case "PaddleSports": "PaddleSports"
            default: summary.sport
            }
        return "HKQuantityTypeIdentifierDistance" + suffix
    }

    mutating func addStatistics(_ attributes: [String: String], quality: inout HealthQuality) {
        let unit = attributes["unit"]
        func read(_ field: String, _ metric: HealthMetric) -> Double? {
            guard let text = attributes[field] else { return nil }
            return HealthUnit.metric(metric)
                .convert(text, unit, quality: &quality, allowZero: metric == .energy)
        }
        switch attributes["type"] {
        case distanceType:
            if let distance = read("sum", .distance) { summary.distance = distance }
        case "HKQuantityTypeIdentifierHeartRate":
            if let mean = read("average", .heartRate) { summary.averageHR = mean }
            if let max = read("maximum", .heartRate) { summary.maximumHR = max }
        case "HKQuantityTypeIdentifierActiveEnergyBurned":
            if let energy = read("sum", .energy) { summary.energy = energy }
        case "HKQuantityTypeIdentifierRunningPower":
            if let power = read("average", .power) { summary.power = power }
        case "HKQuantityTypeIdentifierRunningSpeed":
            if let speed = read("average", .speed) { summary.speed = speed }
        default: break
        }
    }

}
