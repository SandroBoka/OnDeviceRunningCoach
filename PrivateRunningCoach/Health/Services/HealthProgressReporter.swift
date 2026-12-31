import Foundation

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
