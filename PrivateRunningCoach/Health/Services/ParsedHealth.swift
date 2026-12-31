import Foundation

struct ParsedHealth {

    let export: Date
    let period: HealthPeriod
    let window: Range<Date>
    let workouts: [WorkoutDraft]
    let quality: HealthQuality

}
