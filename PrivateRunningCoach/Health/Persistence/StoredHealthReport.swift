import Foundation
import SwiftData

@Model
final class StoredHealthReport {

    var payload: Data

    init(_ report: HealthReport) throws {
        payload = try JSONEncoder().encode(report)
    }

}
