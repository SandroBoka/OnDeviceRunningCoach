import Foundation

enum HealthPeriod: Int, CaseIterable, Codable, Sendable {
    case three = 3, six = 6, twelve = 12, all = 0

    var title: String { self == .all ? "All history" : "\(rawValue) months" }
}

enum HealthMetric: Int, Codable, CaseIterable, Sendable {
    case heartRate, resting, hrv, oxygen, steps, energy, distance, speed, power, sleep

    static let identifiers: [String: Self] = [
        "HKQuantityTypeIdentifierHeartRate": .heartRate,
        "HKQuantityTypeIdentifierRestingHeartRate": .resting,
        "HKQuantityTypeIdentifierHeartRateVariabilitySDNN": .hrv,
        "HKQuantityTypeIdentifierVO2Max": .oxygen,
        "HKQuantityTypeIdentifierStepCount": .steps,
        "HKQuantityTypeIdentifierActiveEnergyBurned": .energy,
        "HKQuantityTypeIdentifierDistanceWalkingRunning": .distance,
        "HKQuantityTypeIdentifierRunningSpeed": .speed,
        "HKQuantityTypeIdentifierRunningPower": .power,
        "HKCategoryTypeIdentifierSleepAnalysis": .sleep,
    ]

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

struct HealthDay: Codable, Identifiable, Sendable, Equatable {

    let date: Date
    var id: Date { date }
    var values: [HealthMetric: Double] = [:]
    var maximumHR: Double?
    var multipleSources: [HealthMetric] = []
    var workoutCount = 0

}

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

struct HealthReport: Codable, Sendable, Equatable {

    let period: HealthPeriod
    let exportDate: Date
    let importedAt: Date
    let firstDay: Date
    let lastDay: Date
    let timeZone: String
    let days: Int
    let workoutCount: Int
    let sports: [String: Int]
    let runsWithHR: Int
    let runsWithDistance: Int
    let runsWithSleep: Int
    let timedRuns: Int
    let runningDistance: Double?
    let runningPace: Double?
    let quality: HealthQuality
    var runs: Int { sports["Running", default: 0] }

}

enum HealthFailure: String, LocalizedError, Sendable {
    case unavailable = "Could not read the file. Download it fully in Files and try again."
    case unsupported = "Choose an Apple Health export ZIP or an uncompressed HealthData XML file."
    case archive = "The ZIP is incomplete, encrypted, unsafe or damaged. Try a new Apple Health export."
    case ambiguous = "Several possible exports were found. Select a single HealthData XML in Files."
    case unsafe = "This export contains unsupported XML declarations, encoding or unsafe content."
    case malformed = "The XML is incomplete or malformed. Try a fresh export."
    case exportDate = "The export needs one valid ExportDate with a time zone."
    case empty =
        "No supported measurements or workouts were found in this period. Try a longer period or another export."
    case limit = "The export exceeds the supported size, date range or complexity limits."
    case space =
        "There is not enough free storage. Free space for the expanded XML and temporary data, then retry."
    case storage =
        "The local health store could not be opened or saved. Check free space and unlock the device before retrying."
    case memory = "Import stopped because available memory was low. Close other apps and try again."
    case interrupted =
        "Import stopped when the app went into the background. Keep the app open during import."

    var errorDescription: String? { rawValue }

    static func classify(_ error: Error, fallback: Self) -> Self {
        if let failure = error as? Self { return failure }
        let ns = error as NSError
        if (ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError)
            || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC))
        {
            return .space
        }
        return fallback
    }
}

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

/// Confined to a single import. Progress never contains file paths or measurement values.
final class HealthProgressReporter {

    private let send: @Sendable (HealthProgress) -> Void
    private var last = ContinuousClock.now
    private var state = HealthProgress()

    init(_ send: @escaping @Sendable (HealthProgress) -> Void) { self.send = send }

    func update(_ stage: HealthProgress.Stage, _ fraction: Double? = nil, counts: HealthQuality? = nil) throws
    {
        try Task.checkCancellation()
        guard stage != state.stage || last.duration(to: .now) >= .milliseconds(150) || fraction == 1 else {
            return
        }
        last = .now
        state.stage = stage
        state.fraction = fraction
        if let counts {
            state.records = counts.records
            state.workouts = counts.workouts
        }
        send(state)
        try Task.checkCancellation()
    }

}
