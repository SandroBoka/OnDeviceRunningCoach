import SwiftUI

struct DailyDetailView: View {

    let day: HealthDay
    let workouts: () -> WorkoutListViewModel

    var body: some View {
        List {
            Section {
                if day.workoutCount > 0 {
                    NavigationLink {
                        WorkoutListView(model: workouts())
                    } label: {
                        LabeledContent("Workouts", value: day.workoutCount.formatted())
                    }
                }

                ForEach(HealthMetric.allCases, id: \.self) { metric in
                    LabeledContent(
                        metric.title, value: HealthFormatter.value(day.values[metric], metric.unit))

                    if metric == .heartRate {
                        LabeledContent(
                            "Maximum heart rate", value: HealthFormatter.value(day.maximumHR, "bpm"))
                    }
                }
            } footer: {
                Text(
                    "Missing measurements are unknown. Sleep includes recorded asleep intervals from the previous noon to this noon."
                )
            }

            if !day.multipleSources.isEmpty {
                Section {
                    ForEach(day.multipleSources, id: \.self) { metric in Text(metric.title) }
                } header: {
                    Text("Multiple sources")
                } footer: {
                    Text(
                        "For each metric, the source with the most distinct samples was used. This is an approximation."
                    )
                }
            }
        }
        .navigationTitle(HealthFormatter.date(day.date))
        .navigationBarTitleDisplayMode(.inline)
    }

}
