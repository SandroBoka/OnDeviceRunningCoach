import SwiftUI

struct WorkoutDetailView: View {

    let workout: HealthWorkout

    var body: some View {
        List {
            Section("Europe/Zagreb") {
                LabeledContent("Start", value: HealthFormatter.date(workout.start, time: true))

                LabeledContent("End", value: HealthFormatter.date(workout.end, time: true))

                LabeledContent("Active time", value: HealthFormatter.duration(workout.active))

                LabeledContent("Elapsed time", value: HealthFormatter.duration(workout.elapsed))

                LabeledContent("Indoor", value: workout.indoor.map { $0 ? "Yes" : "No" } ?? "—")
            }

            Section("Measurements") {
                LabeledContent("Distance", value: HealthFormatter.value(workout.distance, "km"))

                if workout.running { LabeledContent("Pace", value: HealthFormatter.pace(workout.pace)) }

                LabeledContent("Average heart rate", value: HealthFormatter.value(workout.averageHR, "bpm"))

                LabeledContent("Maximum heart rate", value: HealthFormatter.value(workout.maximumHR, "bpm"))

                if workout.running {
                    LabeledContent("Running speed", value: HealthFormatter.value(workout.speed, "km/h"))

                    LabeledContent("Running power", value: HealthFormatter.value(workout.power, "W"))
                }

                LabeledContent("Active energy", value: HealthFormatter.value(workout.energy, "kcal"))

                LabeledContent("Preceding sleep", value: HealthFormatter.value(workout.priorSleep, "h"))
            }

            if workout.overlap || workout.invalidDuration {
                Section("Quality") {
                    if workout.overlap {
                        Text("Overlaps another workout of this sport. Excluded from running totals.")
                    }

                    if workout.invalidDuration {
                        Text("The reported active duration is invalid and has been omitted.")
                    }
                }
            }

            if !workout.derived.isEmpty {
                Section {
                    ForEach(workout.derived, id: \.self) { field in Text(field.rawValue) }
                } header: {
                    Text("Derived from samples")
                } footer: {
                    Text(
                        "Based on matching-source samples during the elapsed workout. This may include pauses."
                    )
                }
            }
        }
        .navigationTitle(workout.sport)
        .navigationBarTitleDisplayMode(.inline)
    }

}
