import SwiftUI
import UniformTypeIdentifiers

struct HealthDataView: View {

    @Bindable var health: HealthViewModel

    var body: some View {
        NavigationStack {
            List {
                switch health.activity {
                case .restoring: ProgressView("Opening local snapshot…")
                case .deleting: ProgressView("Deleting health data…")
                case .importing: importProgress
                case nil:
                    if let failure = health.failure {
                        Section {
                            Label(failure.localizedDescription, systemImage: "exclamationmark.triangle")
                            Button("Retry") { health.retry() }
                        }
                    }
                    if let report = health.report {
                        overview(report)
                    } else if !health.restoreFailed {
                        welcome
                    }
                    if !health.restoreFailed { importControls }
                    if health.report != nil || health.restoreFailed {
                        Section {
                            Button("Delete Health Data", systemImage: "trash", role: .destructive) {
                                health.confirmation = .delete
                            }
                        } footer: {
                            Text("Only the imported summaries in this app will be deleted.")
                        }
                    }
                }
            }
            .navigationTitle("Health Data")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { health.presented = false }.disabled(health.busy)
                }
            }
            .fileImporter(isPresented: $health.pickingFile, allowedContentTypes: [.zip, .xml]) {
                health.picked($0)
            }
            .confirmationDialog(
                "Health Data",
                isPresented: Binding(
                    get: { health.confirmation != nil },
                    set: { if !$0 { health.confirmation = nil } }
                ), presenting: health.confirmation
            ) { choice in
                if choice == .delete {
                    Button("Delete Health Data", role: .destructive) { health.confirmed(choice) }
                } else {
                    Button("Continue to Files") { health.confirmed(choice) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { choice in
                if choice == .delete {
                    Text(
                        "Permanently remove all imported health summaries? Your original file, model, chat and settings will stay intact."
                    )
                } else {
                    Text(confirmationMessage(choice))
                }
            }
        }
        .environment(\.timeZone, HealthTime.zone)
        .environment(\.calendar, HealthTime.calendar)
        .interactiveDismissDisabled(health.busy)
    }

    private func confirmationMessage(_ choice: HealthViewModel.Confirmation) -> String {
        var lines: [String] = []
        if choice == .replace {
            lines.append(
                "A successful import will replace all current health summaries. Cancelling or a failed import keeps them."
            )
        }
        if health.modelLoaded {
            lines.append(
                "After you pick a file, Qwen will unload to free memory. Your conversation will stay available."
            )
        }
        return lines.joined(separator: "\n\n")
    }

    private var welcome: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "heart.text.square.fill").font(.largeTitle).foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("Your local snapshot").font(.title2.bold())
                Text(
                    "Export your data from Apple Health and choose the ZIP or XML in Files. Import a new export to see later workouts."
                )
                Label("Stored on this device. Never shared with Qwen.", systemImage: "lock.fill")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
        }
    }

    private var importControls: some View {
        Section {
            Picker("Period", selection: $health.period) {
                ForEach(HealthPeriod.allCases, id: \.self) { period in Text(period.title).tag(period) }
            }
            Button(
                health.report == nil ? "Import Apple Health Data" : "Replace Import",
                systemImage: "square.and.arrow.down"
            ) {
                health.requestImport()
            }
        } header: {
            Text("Import from Files")
        } footer: {
            Text(
                "The export day is excluded because it may be incomplete. Dates use Europe/Zagreb. New workouts require a new export."
            )
        }
    }

    private var importProgress: some View {
        Section {
            let state = health.progress
            Text(health.stopping ? "Cancelling…" : state.stage.rawValue).font(.headline)
            if let value = state.fraction {
                ProgressView(value: value) { Text(value.formatted(.percent)) }
            } else {
                ProgressView().accessibilityLabel(state.stage.rawValue)
            }
            LabeledContent("Period", value: health.period.title)
            LabeledContent("Records read", value: state.records.formatted())
            LabeledContent("Workouts read", value: state.workouts.formatted())
            Button("Cancel", role: .cancel) { health.cancel() }.disabled(health.stopping)
        } footer: {
            Text("Keep the app open. The previous snapshot stays available until this import succeeds.")
        }
    }

    @ViewBuilder private func overview(_ report: HealthReport) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(report.period.title).font(.headline).foregroundStyle(.tint)
                Text(HealthDisplay.date(report.firstDay) + " – " + HealthDisplay.date(report.lastDay))
                    .font(.title3.bold())
                Text("\(report.days) daily summaries · \(report.timeZone)").font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Export date", value: HealthDisplay.date(report.exportDate))
            LabeledContent("Last import", value: HealthDisplay.date(report.importedAt, time: true))
        } header: {
            Label("Local snapshot", systemImage: "lock.fill")
        } footer: {
            Text("A day without records does not imply inactivity. This snapshot is never sent to Qwen.")
        }

        Section("Explore") {
            NavigationLink {
                WorkoutList(report: report, reader: health.reader)
            } label: {
                LabeledContent("Workouts", value: report.workoutCount.formatted())
            }
            NavigationLink {
                DailyList(report: report, reader: health.reader)
            } label: {
                LabeledContent("Daily Metrics", value: report.days.formatted())
            }
            NavigationLink("Import Quality") { QualityView(report: report) }
        }
        Section {
            LabeledContent("Runs", value: report.runs.formatted())
            LabeledContent("Running distance", value: HealthDisplay.value(report.runningDistance, "km"))
            LabeledContent("Weighted pace", value: HealthTime.pace(report.runningPace))
            LabeledContent(
                "Days with sleep", value: coverage(report.quality.coverage[.sleep, default: 0], report.days))
        } header: {
            Text("Activity")
        } footer: {
            Text(
                "Distance is unavailable when any run overlaps or lacks distance. Pace uses \(report.timedRuns) non-overlapping runs with active time and distance."
            )
        }

        Section("Running coverage") {
            LabeledContent("Average heart rate", value: coverage(report.runsWithHR, report.runs))
            LabeledContent("Non-overlapping distance", value: coverage(report.runsWithDistance, report.runs))
            LabeledContent("Preceding sleep", value: coverage(report.runsWithSleep, report.runs))
        }
        Section("Workouts by sport") {
            if report.sports.isEmpty { Text("No workouts recorded").foregroundStyle(.secondary) }
            ForEach(report.sports.keys.sorted(), id: \.self) { sport in
                LabeledContent(sport, value: report.sports[sport, default: 0].formatted())
            }
        }
    }

    private func coverage(_ count: Int, _ total: Int) -> String {
        total == 0 ? "—" : "\(count) of \(total)"
    }

}

private struct QualityView: View {

    let report: HealthReport
    private var quality: HealthQuality { report.quality }

    var body: some View {
        List {
            Section("Processed") {
                row("Records read", quality.records)
                row("Workouts read", quality.workouts)
                row("Duplicate samples removed", quality.duplicateSamples)
                row("Duplicate workouts removed", quality.duplicateWorkouts)
                row("Workouts with overlaps", quality.overlaps)
                row("Days with multiple sources", quality.multipleSourceDays)
            }
            Section("Skipped or incomplete") {
                row("Unsupported records", quality.unsupportedRecords)
                row("Outside period", quality.outsidePeriod)
                row("Invalid dates", quality.invalidDates)
                row("Invalid or unfinished workouts", quality.invalidWorkouts)
                row("Invalid active durations", quality.invalidDurations)
                row("Invalid measurements", quality.invalidValues)
                row("Other sleep categories", quality.ignoredSleep)
            }
            Section("Unsupported units by metric") {
                if quality.unsupportedUnits.isEmpty { Text("None") }
                ForEach(quality.unsupportedUnits.keys.sorted(), id: \.self) { key in
                    row(key, quality.unsupportedUnits[key, default: 0])
                }
            }
            Section("VO₂ max samples") {
                row("Valid before deduplication", quality.oxygenProcessed)
                row("Unsupported units", quality.oxygenUnsupported)
                row("Invalid values", quality.oxygenInvalid)
            }
            Section("Days with measurements") {
                ForEach(HealthMetric.allCases, id: \.self) { metric in
                    LabeledContent(
                        metric.title, value: "\(quality.coverage[metric,default:0]) of \(report.days)")
                }
            }
        }
        .navigationTitle("Import Quality").navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, _ count: Int) -> some View {
        LabeledContent(title, value: count.formatted())
    }

}
