import SwiftUI

struct HealthQualityView: View {

    private var quality: HealthQuality { report.quality }

    let report: HealthReport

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
        .navigationTitle("Import Quality")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, _ count: Int) -> some View {
        LabeledContent(title, value: count.formatted())
    }

}
