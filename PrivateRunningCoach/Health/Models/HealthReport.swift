import Foundation

struct HealthReport: Codable, Sendable, Equatable {

    let period: HealthPeriod
    let exportDate: Date
    let importedAt: Date
    let firstDay: Date
    let lastDay: Date
    let timeZone: String
    let days: Int
    let workoutCount: Int
    let sports: [String: Int]
    let runsWithHR: Int
    let runsWithDistance: Int
    let runsWithSleep: Int
    let timedRuns: Int
    let runningDistance: Double?
    let runningPace: Double?
    let quality: HealthQuality

    var runs: Int { sports["Running", default: 0] }

}
