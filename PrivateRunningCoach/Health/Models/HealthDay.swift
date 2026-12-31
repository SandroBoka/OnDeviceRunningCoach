import Foundation

struct HealthDay: Codable, Identifiable, Sendable, Equatable {

    let date: Date
    var id: Date { date }
    var values: [HealthMetric: Double] = [:]
    var maximumHR: Double?
    var multipleSources: [HealthMetric] = []
    var workoutCount = 0

}
