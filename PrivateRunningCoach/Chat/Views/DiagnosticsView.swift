import SwiftUI

struct DiagnosticsView: View {

    private var metrics: ResponseMetrics { chat.metrics }

    let chat: ChatViewModel

    var body: some View {
        List {
            Section("Model") {
                LabeledContent("File", value: chat.selected?.id ?? "—")

                LabeledContent("Backend", value: chat.loaded?.backend ?? "—")

                LabeledContent("Requested tokens", value: String(chat.settings.window))

                LabeledContent("Effective tokens", value: number(chat.loaded?.context))

                LabeledContent("Verify & load", value: seconds(chat.loaded?.loadTime))
            }

            Section {
                LabeledContent("Input tokens", value: number(metrics.usage?.input))

                LabeledContent(
                    "Generated tokens", value: metrics.finish == nil ? "—" : String(metrics.generated))

                LabeledContent("Omitted turns", value: number(metrics.usage?.omitted))

                LabeledContent("First visible text", value: seconds(metrics.firstText))

                LabeledContent("Total response", value: seconds(metrics.total))

                LabeledContent("Tokens per second", value: decimal(metrics.tokensPerSecond))

                LabeledContent("Finish", value: metrics.finish?.rawValue ?? "—")
            } header: {
                Text("Last response")
            } footer: {
                Text(
                    "Response time includes prompt processing. Speed is measured from the first to last generated token. A dash means unavailable."
                )
            }
        }
        .monospacedDigit()
        .navigationTitle("Diagnostics")
    }

    private func number(_ value: Int?) -> String {
        value.map(String.init) ?? "—"
    }

    private func decimal(_ value: Double?) -> String {
        value?.formatted(.number.precision(.fractionLength(2))) ?? "—"
    }

    private func seconds(_ value: TimeInterval?) -> String {
        value == nil ? "—" : decimal(value) + " s"
    }

}
