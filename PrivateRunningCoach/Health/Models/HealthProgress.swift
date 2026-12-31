import Foundation

struct HealthProgress: Sendable {

    enum Stage: String, Sendable {
        case inspecting = "Checking export"
        case extracting = "Preparing XML"
        case parsing = "Reading records"
        case workouts = "Summarizing workouts"
        case days = "Summarizing days"
        case saving = "Saving snapshot"
    }

    var stage: Stage = .inspecting
    var fraction: Double?
    var records = 0
    var workouts = 0

}
