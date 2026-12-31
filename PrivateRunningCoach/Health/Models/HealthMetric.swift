import Foundation

enum HealthMetric: Int, Codable, CaseIterable, Sendable {
    case heartRate, resting, hrv, oxygen, steps, energy, distance, speed, power, sleep

    var title: String {
        switch self {
        case .heartRate: "Mean heart rate"
        case .resting: "Resting heart rate"
        case .hrv: "HRV (SDNN)"
        case .oxygen: "VO₂ max"
        case .steps: "Steps"
        case .energy: "Active energy"
        case .distance: "Walking and running"
        case .speed: "Running speed"
        case .power: "Running power"
        case .sleep: "Recorded sleep"
        }
    }

    var unit: String {
        switch self {
        case .heartRate, .resting: "bpm"
        case .hrv: "ms"
        case .oxygen: "mL/kg/min"
        case .steps: "steps"
        case .energy: "kcal"
        case .distance: "km"
        case .speed: "km/h"
        case .power: "W"
        case .sleep: "h"
        }
    }

    var additive: Bool { self == .steps || self == .energy || self == .distance }
    var median: Bool { self == .resting || self == .hrv || self == .oxygen }
}
