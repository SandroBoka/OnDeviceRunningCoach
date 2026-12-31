import SwiftUI
import UniformTypeIdentifiers

struct HealthDataView: View {

    @Bindable var health: HealthViewModel
    @Environment(\.dismiss) private var dismiss
    #if DEBUG
    @Environment(ChatViewModel.self) private var chat
    #endif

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

                    #if DEBUG
                    Section("Development") {
                        CoachChecksView(chat: chat)

                        NavigationLink {
                            AnalysisPlaygroundView(model: health.playground)
                        } label: {
                            Label("Analytics Playground", systemImage: "chart.xyaxis.line")
                        }
                        .disabled(checking)
                    }
                    #endif

                    if !health.restoreFailed { importControls.disabled(checking) }

                    if health.report != nil || health.restoreFailed {
                        Section {
                            Button("Delete Health Data", systemImage: "trash", role: .destructive) {
                                health.confirmation = .delete
                            }
                            .disabled(checking)
                        } footer: {
                            Text("Only the imported summaries in this app will be deleted.")
                        }
                    }
                }
            }
            .navigationTitle("Health Data")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(health.busy || checking)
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
                        "Remove all imported summaries and clear the health conversation? Your original file, model, ordinary chat and settings will stay intact."
                    )
                } else {
                    Text(confirmationMessage(choice))
                }
            }
        }
        .environment(\.timeZone, HealthTime.zone)
        .environment(\.calendar, HealthTime.calendar)
        .interactiveDismissDisabled(health.busy || checking)
    }

    private var checking: Bool {
        #if DEBUG
        chat.checkStatus != nil
        #else
        false
        #endif
    }

}

private extension HealthDataView {

    var welcome: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "heart.text.square.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)

                Text("Your local snapshot")
                    .font(.title2.bold())

                Text(
                    "Export your data from Apple Health and choose the ZIP or XML in Files. Import a new export to see later workouts."
                )

                Label(
                    "Only selected summaries go to local Qwen when Use Health Data is on.",
                    systemImage: "lock.fill"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
        }
    }

    var importControls: some View {
        Section {
            Picker("Period", selection: $health.period) {
                ForEach(HealthPeriod.allCases, id: \.self) { period in
                    Text(period.title)
                        .tag(period)
                }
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

    var importProgress: some View {
        Section {
            let state = health.progress

            Text(health.stopping ? "Cancelling…" : state.stage.rawValue)
                .font(.headline)

            if let value = state.fraction {
                ProgressView(value: value) { Text(value.formatted(.percent)) }
            } else {
                ProgressView()
                    .accessibilityLabel(state.stage.rawValue)
            }

            LabeledContent("Period", value: health.period.title)

            LabeledContent("Records read", value: state.records.formatted())

            LabeledContent("Workouts read", value: state.workouts.formatted())

            Button("Cancel", role: .cancel) { health.cancel() }
                .disabled(health.stopping)
        } footer: {
            Text("Keep the app open. The previous snapshot stays available until this import succeeds.")
        }
    }

    func confirmationMessage(_ choice: HealthViewModel.Confirmation) -> String {
        var lines: [String] = []

        if choice == .replace {
            lines.append(
                "A successful import will replace all current health summaries and clear the health conversation. Cancelling or a failed import keeps them."
            )
        }

        if health.modelLoaded {
            lines.append(
                "After you pick a file, Qwen will unload to free memory. Ordinary chat will stay available."
            )
        }
        return lines.joined(separator: "\n\n")
    }

    @ViewBuilder func overview(_ report: HealthReport) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(report.period.title)
                    .font(.headline)
                    .foregroundStyle(.tint)

                Text(HealthFormatter.date(report.firstDay) + " – " + HealthFormatter.date(report.lastDay))
                    .font(.title3.bold())

                Text("\(report.days) daily summaries · \(report.timeZone)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            LabeledContent("Export date", value: HealthFormatter.date(report.exportDate))

            LabeledContent("Last import", value: HealthFormatter.date(report.importedAt, time: true))
        } header: {
            Label("Local snapshot", systemImage: "lock.fill")
        } footer: {
            Text(
                "A day without records does not imply inactivity. Use Health Data lets Qwen process selected summaries on this device."
            )
        }

        Section("Explore") {
            NavigationLink {
                WorkoutListView(model: health.workoutList(for: report))
            } label: {
                LabeledContent("Workouts", value: report.workoutCount.formatted())
            }

            NavigationLink {
                DailyListView(model: health.dailyList(for: report))
            } label: {
                LabeledContent("Daily Metrics", value: report.days.formatted())
            }

            NavigationLink("Import Quality") { HealthQualityView(report: report) }
        }

        Section {
            LabeledContent("Runs", value: report.runs.formatted())

            LabeledContent("Running distance", value: HealthFormatter.value(report.runningDistance, "km"))

            LabeledContent("Weighted pace", value: HealthFormatter.pace(report.runningPace))

            LabeledContent(
                "Days with sleep",
                value: HealthFormatter.coverage(report.quality.coverage[.sleep, default: 0], report.days))
        } header: {
            Text("Activity")
        } footer: {
            Text(
                "Distance is unavailable when any run overlaps or lacks distance. Pace uses \(report.timedRuns) non-overlapping runs with active time and distance."
            )
        }

        Section("Running coverage") {
            LabeledContent(
                "Average heart rate", value: HealthFormatter.coverage(report.runsWithHR, report.runs))

            LabeledContent(
                "Non-overlapping distance",
                value: HealthFormatter.coverage(report.runsWithDistance, report.runs))

            LabeledContent(
                "Preceding sleep", value: HealthFormatter.coverage(report.runsWithSleep, report.runs))
        }

        Section("Workouts by sport") {
            if report.sports.isEmpty {
                Text("No workouts recorded")
                    .foregroundStyle(.secondary)
            }

            ForEach(report.sports.keys.sorted(), id: \.self) { sport in
                LabeledContent(sport, value: report.sports[sport, default: 0].formatted())
            }
        }
    }

}
