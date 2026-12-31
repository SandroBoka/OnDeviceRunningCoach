import SwiftUI

enum HealthDisplay {
    static func date(_ date: Date, time: Bool = false) -> String {
        let style = Date.FormatStyle(
            date: .abbreviated, time: time ? .shortened : .omitted,
            calendar: HealthTime.calendar, timeZone: HealthTime.zone)
        return date.formatted(style)
    }

    static func value(_ value: Double?, _ unit: String) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.precision(.fractionLength(0...2))) + " " + unit
    }

    static func duration(_ seconds: Double?) -> String {
        guard let seconds else { return "—" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }
}

private struct HistoryRequest: Hashable {

    let date: Date?
    let sport: String?
    let offset: Int

}

struct WorkoutList: View {

    let report: HealthReport
    let reader: any HealthSummaryReading
    var day: HealthDay?
    @State private var page = HealthHistoryModel()

    private var total: Int {
        if let day { return day.workoutCount }
        if let sport = page.sport { return report.sports[sport, default: 0] }
        return report.workoutCount
    }

    var body: some View {
        @Bindable var page = page
        let query = HistoryRequest(date: day?.date, sport: page.sport, offset: page.offset)
        List {
            if let day {
                Text(HealthDisplay.date(day.date)).font(.headline)
            } else {
                Picker("Sport", selection: $page.sport) {
                    Text("All sports").tag(String?.none)
                    ForEach(Set(report.sports.keys).union(["Running"]).sorted(), id: \.self) { sport in
                        Text(sport).tag(Optional(sport))
                    }
                }
            }
            if page.loading {
                ProgressView("Opening workouts…")
            } else if page.failed {
                Text("Could not read workouts. Reopen Health Data to retry.")
            } else if total == 0 {
                Text("No matching workouts recorded.").foregroundStyle(.secondary)
            } else {
                ForEach(page.workouts) { item in
                    NavigationLink {
                        WorkoutDetail(workout: item)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.sport).font(.headline)
                            Text(HealthDisplay.date(item.start, time: true)).font(.subheadline)
                            Text(
                                [
                                    HealthDisplay.value(item.distance, "km"),
                                    HealthDisplay.duration(item.active),
                                ]
                                .joined(separator: " · ")
                            )
                            .foregroundStyle(.secondary).font(.subheadline).monospacedDigit()
                            if item.overlap {
                                Label("Overlap", systemImage: "exclamationmark.triangle").font(.caption)
                            }
                        }
                    }
                }
            }
            HistoryPaging(page: page, total: total)
        }
        .navigationTitle("Workouts").navigationBarTitleDisplayMode(.inline)
        .task(id: query) {
            if page.date != day?.date { page.date = day?.date }
            await page.load(reader, daily: false)
        }
    }

}

private struct HistoryPaging: View {

    let page: HealthHistoryModel
    let total: Int

    var body: some View {
        if total > HealthRepository.pageSize {
            Section {
                HStack {
                    Button("Newer", action: page.later).disabled(page.offset == 0)
                    Spacer()
                    Button("Older", action: page.earlier)
                        .disabled(page.offset + HealthRepository.pageSize >= total)
                }
                .buttonStyle(.borderless).disabled(page.loading)
            } footer: {
                Text("\(page.offset+1)–\(min(total,page.offset+HealthRepository.pageSize)) of \(total)")
            }
        }
    }

}

private struct WorkoutDetail: View {

    let workout: HealthWorkout

    var body: some View {
        List {
            Section("Europe/Zagreb") {
                LabeledContent("Start", value: HealthDisplay.date(workout.start, time: true))
                LabeledContent("End", value: HealthDisplay.date(workout.end, time: true))
                LabeledContent("Active time", value: HealthDisplay.duration(workout.active))
                LabeledContent("Elapsed time", value: HealthDisplay.duration(workout.elapsed))
                LabeledContent("Indoor", value: workout.indoor.map { $0 ? "Yes" : "No" } ?? "—")
            }
            Section("Measurements") {
                LabeledContent("Distance", value: HealthDisplay.value(workout.distance, "km"))
                if workout.running { LabeledContent("Pace", value: HealthTime.pace(workout.pace)) }
                LabeledContent("Average heart rate", value: HealthDisplay.value(workout.averageHR, "bpm"))
                LabeledContent("Maximum heart rate", value: HealthDisplay.value(workout.maximumHR, "bpm"))
                if workout.running {
                    LabeledContent("Running speed", value: HealthDisplay.value(workout.speed, "km/h"))
                    LabeledContent("Running power", value: HealthDisplay.value(workout.power, "W"))
                }
                LabeledContent("Active energy", value: HealthDisplay.value(workout.energy, "kcal"))
                LabeledContent("Preceding sleep", value: HealthDisplay.value(workout.priorSleep, "h"))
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
        .navigationTitle(workout.sport).navigationBarTitleDisplayMode(.inline)
    }

}

struct DailyList: View {

    let report: HealthReport
    let reader: any HealthSummaryReading
    @State private var page = HealthHistoryModel()

    var body: some View {
        let upper = page.date ?? report.lastDay
        let query = HistoryRequest(date: upper, sport: nil, offset: page.offset)
        let total =
            (HealthTime.calendar.dateComponents([.day], from: report.firstDay, to: upper).day ?? 0) + 1
        List {
            DatePicker(
                "Show through", selection: Binding(get: { upper }, set: { page.date = HealthTime.day($0) }),
                in: report.firstDay...report.lastDay, displayedComponents: .date)
            if page.date != nil { Button("Show latest") { page.date = nil } }
            if page.loading {
                ProgressView("Opening days…")
            } else if page.failed {
                Text("Could not read days. Reopen Health Data to retry.")
            } else {
                ForEach(page.days) { day in
                    NavigationLink {
                        DailyDetail(day: day, report: report, reader: reader)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(HealthDisplay.date(day.date)).font(.headline)
                            if day.values.isEmpty && day.workoutCount == 0 {
                                Text("No records").font(.subheadline).foregroundStyle(.secondary)
                            } else {
                                Text("\(day.workoutCount) workouts · \(day.values.count) metrics")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            if !day.multipleSources.isEmpty {
                                Label("Multiple sources", systemImage: "square.stack").font(.caption)
                            }
                        }
                    }
                }
            }
            HistoryPaging(page: page, total: total)
        }
        .navigationTitle("Daily Metrics").navigationBarTitleDisplayMode(.inline)
        .task(id: query) { await page.load(reader, daily: true) }
    }

}

private struct DailyDetail: View {

    let day: HealthDay
    let report: HealthReport
    let reader: any HealthSummaryReading

    var body: some View {
        List {
            Section {
                if day.workoutCount > 0 {
                    NavigationLink {
                        WorkoutList(report: report, reader: reader, day: day)
                    } label: {
                        LabeledContent("Workouts", value: day.workoutCount.formatted())
                    }
                }
                ForEach(HealthMetric.allCases, id: \.self) { metric in
                    LabeledContent(metric.title, value: HealthDisplay.value(day.values[metric], metric.unit))
                    if metric == .heartRate {
                        LabeledContent("Maximum heart rate", value: HealthDisplay.value(day.maximumHR, "bpm"))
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
        .navigationTitle(HealthDisplay.date(day.date)).navigationBarTitleDisplayMode(.inline)
    }

}
