import Foundation

struct HealthSnapshot: Sendable {

    let report: HealthReport
    let workouts: [HealthWorkout]
    let days: [HealthDay]

}
