import Foundation
import SwiftData

@Model
final class StoredHealthDay {

    var date: Date
    var payload: Data

    init(_ day: HealthDay) throws {
        date = day.date
        payload = try JSONEncoder().encode(day)
    }

}
