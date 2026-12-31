import Foundation
import SwiftData

@Model
final class StoredHealthWorkout {

    var start: Date
    var ordinal: Int
    var sport: String
    var payload: Data

    init(_ workout: HealthWorkout) throws {
        start = workout.start
        ordinal = workout.id
        sport = workout.sport
        payload = try JSONEncoder().encode(workout)
    }

}
