import Foundation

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
