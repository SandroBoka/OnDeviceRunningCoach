#if DEBUG
import SwiftUI

struct AnalysisPlaygroundView: View {

    @Bindable var model: AnalysisPlaygroundModel

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                source

                if model.hasSource {
                    analysis

                    period

                    options

                    actions
                        .id("analysisAction")
                }

                if let preview = model.preview {
                    AnalysisResultView(preview: preview, source: model.source)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: model.preview != nil) { _, visible in
                if visible { proxy.scrollTo("analysisAction", anchor: .top) }
            }
        }
        .navigationTitle("Analytics Playground")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.calendar, model.calendar)
        .environment(\.timeZone, model.zone)
        .onDisappear { model.clear() }
    }

    private var source: some View {
        Section {
            sourceButton(.imported, icon: "lock.fill")
                .disabled(!model.hasImport)
                .opacity(model.hasImport ? 1 : 0.5)

            sourceButton(.synthetic, icon: "flask")
        } header: {
            Text("Data source")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if !model.hasSource {
                    Text("No completed import. Select the synthetic example to try the calculations.")
                }

                if model.source == .synthetic {
                    Text("Seven fictional runs. Preceding sleep only. No daily sleep measurements.")
                }

                if let label = model.snapshotLabel {
                    Text(label)
                }
            }
        }
    }

    private var analysis: some View {
        Section {
            Picker("Analysis", selection: $model.settings.intent) {
                ForEach(AnalysisIntent.supported, id: \.self) { intent in
                    Text(intent.title)
                        .tag(intent)
                }
            }

            if model.settings.intent == .activity {
                Picker("Sport", selection: $model.settings.sport) {
                    Text("All sports")
                        .tag(String?.none)

                    ForEach(model.sports, id: \.self) { sport in
                        Text(AnalysisGroup.sportName(sport))
                            .tag(Optional(sport))
                    }
                }
            }

            if model.settings.intent == .runTrend {
                Picker("Buckets", selection: $model.settings.buckets) {
                    Text("Rolling weeks")
                        .tag(AnalysisAggregation.rollingWeeks)

                    Text("Rolling months")
                        .tag(AnalysisAggregation.rollingMonths)

                    Text("Calendar weeks")
                        .tag(AnalysisAggregation.calendarWeeks)

                    Text("Calendar months")
                        .tag(AnalysisAggregation.calendarMonths)
                }
            }
        }
    }

    private var period: some View {
        Section {
            Picker("Period", selection: $model.settings.period) {
                ForEach(AnalysisSettings.Period.allCases, id: \.self) { period in
                    Text(period.rawValue)
                        .tag(period)
                }
            }

            if model.settings.period == .rolling {
                LabeledContent("Length") {
                    TextField("Length", text: $model.settings.length)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }

                Picker("Unit", selection: $model.settings.unit) {
                    ForEach(AnalysisPeriod.Unit.allCases, id: \.self) { unit in
                        Text(unit.rawValue.capitalized)
                            .tag(unit)
                    }
                }
            }

            if model.settings.period == .custom {
                DatePicker("First day", selection: $model.settings.first, displayedComponents: .date)

                DatePicker("Last day", selection: $model.settings.last, displayedComponents: .date)
            }
        } header: {
            Text(model.settings.intent == .plan ? "Historical input" : "Date range")
        } footer: {
            Text("Dates are inclusive. Weeks start Monday. Presets end at or before the snapshot anchor.")
        }
    }

    @ViewBuilder private var options: some View {
        if !model.settings.intent.metrics.isEmpty {
            Section {
                DisclosureGroup("Metrics") {
                    ForEach(model.settings.intent.metrics, id: \.self) { metric in
                        Toggle(metric.title, isOn: selection(metric))
                            .disabled(model.settings.intent.requiredMetrics.contains(metric))
                    }
                }

                if model.settings.showHeartRate {
                    Picker("Per-run mean HR", selection: $model.settings.heartRate) {
                        Text("Median")
                            .tag(AnalysisAggregation.median)

                        Text("Median and mean")
                            .tag(AnalysisAggregation.mean)
                    }
                }
            }
        }

        if model.settings.intent == .plan {
            Section {
                Toggle("Include future plan length", isOn: $model.settings.includePlanLength)

                if model.settings.includePlanLength {
                    LabeledContent("Future days") {
                        TextField("Future days", text: $model.settings.planLength)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                }
            } footer: {
                Text("Historical evidence only. Future days do not change the selected history.")
            }
        }
    }

    private var actions: some View {
        Section {
            if model.running {
                ProgressView("Running analysis…")

                Button("Cancel", role: .cancel) { model.clear() }
            } else {
                Button("Run Analysis", systemImage: "play.fill") { model.run() }
                    .font(.headline)
            }

            if let message = model.message {
                Label(message, systemImage: "exclamationmark.triangle")
            }
        }
    }

    private func selection(_ metric: AnalysisMetric) -> Binding<Bool> {
        Binding(
            get: { model.settings.metrics.contains(metric) },
            set: { model.settings.set(metric, enabled: $0) })
    }

    private func sourceButton(_ source: AnalysisPlaygroundModel.Source, icon: String) -> some View {
        let selected = model.hasSource && model.source == source
        return Button {
            model.select(source)
        } label: {
            HStack {
                Label(source.rawValue, systemImage: icon)
                    .font(selected ? .headline : .body)

                Spacer()

                if selected {
                    Image(systemName: "checkmark")
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

}
#endif
