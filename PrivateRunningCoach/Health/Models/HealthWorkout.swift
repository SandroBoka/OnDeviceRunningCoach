import Foundation

enum DerivedField: String, Codable, Sendable {
    case meanHR = "Average heart rate"
    case maxHR = "Maximum heart rate"
    case speed = "Running speed"
    case power = "Running power"
}

struct HealthWorkout: Codable, Identifiable, Sendable, Equatable {

    var id: Int
    let sport: String
    let start: Date
    let end: Date
    var active: Double?
    var distance: Double?
    var averageHR: Double?
    var maximumHR: Double?
    var speed: Double?
    var power: Double?
    var energy: Double?
    var indoor: Bool?
    var priorSleep: Double?
    var invalidDuration = false
    var overlap = false
    var derived: [DerivedField] = []

    var elapsed: Double { end.timeIntervalSince(start) }
    var running: Bool { sport == "Running" }
    var pace: Double? {

        guard running, let active, let distance, distance > 0 else { return nil }

        return active / distance
    }

    var completeness: Int {
        [active, distance, averageHR, maximumHR, speed, power, energy].compactMap { $0 }.count
            + (indoor == nil ? 0 : 1)
    }

}
