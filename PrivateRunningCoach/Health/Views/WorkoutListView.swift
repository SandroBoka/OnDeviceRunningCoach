import SwiftUI

struct WorkoutListView: View {

    @State var model: WorkoutListViewModel

    var body: some View {
        @Bindable var model = model
        let page = model.page

        List {
            if let day = model.day {
                Text(HealthFormatter.date(day.date))
                    .font(.headline)
            } else {
                Picker("Sport", selection: $model.sport) {
                    Text("All sports")
                        .tag(String?.none)

                    ForEach(model.sports, id: \.self) { sport in
                        Text(sport)
                            .tag(Optional(sport))
                    }
                }
            }

            if page.loading {
                ProgressView("Opening workouts…")
            } else if page.failed {
                Text("Could not read workouts. Reopen Health Data to retry.")
            } else if page.total == 0 {
                Text("No matching workouts recorded.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(page.rows) { item in
                    NavigationLink {
                        WorkoutDetailView(workout: item)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.sport)
                                .font(.headline)

                            Text(HealthFormatter.date(item.start, time: true))
                                .font(.subheadline)

                            Text(
                                [
                                    HealthFormatter.value(item.distance, "km"),
                                    HealthFormatter.duration(item.active),
                                ]
                                .joined(separator: " · ")
                            )
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                            .monospacedDigit()

                            if item.overlap {
                                Label("Overlap", systemImage: "exclamationmark.triangle")
                                    .font(.caption)
                            }
                        }
                    }
                }
            }

            HistoryPagingView(page: page)
        }
        .navigationTitle("Workouts")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: page.requestID) { await model.load() }
    }

}
