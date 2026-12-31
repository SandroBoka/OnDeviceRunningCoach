import SwiftUI

struct DailyListView: View {

    @State var model: DailyListViewModel

    var body: some View {
        @Bindable var model = model
        let page = model.page

        List {
            DatePicker(
                "Show through", selection: $model.through, in: model.dateRange, displayedComponents: .date)

            if model.hasDateFilter { Button("Show latest", action: model.showLatest) }

            if page.loading {
                ProgressView("Opening days…")
            } else if page.failed {
                Text("Could not read days. Reopen Health Data to retry.")
            } else {
                ForEach(page.rows) { day in
                    NavigationLink {
                        DailyDetailView(day: day) { model.workouts(on: day) }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(HealthFormatter.date(day.date))
                                .font(.headline)

                            if day.values.isEmpty && day.workoutCount == 0 {
                                Text("No records")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("\(day.workoutCount) workouts · \(day.values.count) metrics")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }

                            if !day.multipleSources.isEmpty {
                                Label("Multiple sources", systemImage: "square.stack")
                                    .font(.caption)
                            }
                        }
                    }
                }
            }

            HistoryPagingView(page: page)
        }
        .navigationTitle("Daily Metrics")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: page.requestID) { await model.load() }
    }

}
