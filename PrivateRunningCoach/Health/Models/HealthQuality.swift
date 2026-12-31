import Foundation

struct HealthQuality: Codable, Sendable, Equatable {

    var records = 0
    var workouts = 0
    var unsupportedRecords = 0
    var outsidePeriod = 0
    var invalidDates = 0
    var invalidWorkouts = 0
    var invalidDurations = 0
    var invalidValues = 0
    var ignoredSleep = 0
    var unsupportedUnits: [String: Int] = [:]
    var oxygenProcessed = 0
    var oxygenUnsupported = 0
    var oxygenInvalid = 0
    var duplicateSamples = 0
    var duplicateWorkouts = 0
    var overlaps = 0
    var multipleSourceDays = 0
    var coverage: [HealthMetric: Int] = [:]

}
