#if DEBUG
import SwiftUI

struct AnalysisResultView: View {

    let preview: AnalysisPreview
    let source: AnalysisPlaygroundModel.Source

    var body: some View {
        Section {
            Text(source.rawValue)
                .font(.subheadline.bold())
                .foregroundStyle(.tint)

            if let headline = preview.headline {
                Text(headline)
                    .font(.title3.bold())
            }

            if let coverage = result.coverage {
                LabeledContent("History anchor", value: coverage.anchor)

                LabeledContent("Requested", value: coverage.requested.description)

                LabeledContent("Covered", value: coverage.actual?.description ?? "No intersection")
            }

            if !result.method.isEmpty {
                Text(result.method)
                    .font(.callout)
            }

            ForEach(result.limitations, id: \.self) { line in
                Text(line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(preview.status)
        }

        ForEach(result.groups.indices, id: \.self) { index in
            Section {
                AnalysisGroupView(group: result.groups[index])
            }
        }

        if !result.evidence.isEmpty {
            AnalysisEvidenceView(result: result)
        }

        Section {
            LabeledContent("Analysis time", value: preview.duration)

            LabeledContent("Facts size", value: preview.size)

            DisclosureGroup("Facts JSON") {
                Text(verbatim: preview.json)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Text("Compact local facts. Timing and byte count are separate. No model is used.")
        }
    }

    private var result: AnalysisResult { preview.result }

}

private struct AnalysisEvidenceView: View {

    @State private var page = 0

    private let pageSize = 10

    let result: AnalysisResult

    var body: some View {
        Section {
            DisclosureGroup(result.intent.evidenceTitle) {
                if result.evidence.count > pageSize {
                    Stepper(pageLabel, value: $page, in: 0...lastPage)
                }

                ForEach(indices, id: \.self) { index in
                    AnalysisGroupView(group: result.evidence[index])
                }
            }
        } footer: {
            Text(coverage)
        }
    }

    private var lastPage: Int { (result.evidence.count - 1) / pageSize }
    private var indices: Range<Int> {
        let start = min(page, lastPage) * pageSize
        return start..<min(start + pageSize, result.evidence.count)
    }
    private var pageLabel: String {
        "Rows \(indices.lowerBound + 1)–\(indices.upperBound) of \(result.evidence.count)"
    }
    private var coverage: String {
        let included = min(AnalysisResult.evidenceLimit, result.evidence.count)
        return "\(result.evidence.count) of \(result.totalEvidence) shown · \(included) in Facts JSON"
    }

}

private struct AnalysisGroupView: View {

    let group: AnalysisGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            if let period = group.period {
                Text(period.description)
                    .font(.subheadline)
            }

            if let counts = group.counts {
                Text(counts)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            ForEach(group.facts.indices, id: \.self) { index in
                fact(group.facts[index])
            }

            if let indoor = group.indoor {
                LabeledContent("Category", value: indoor.rawValue.capitalized)
            }

            if let flags = group.flagDescription {
                LabeledContent("Import flags", value: flags)
            }
        }
        .padding(.vertical, 4)
    }

    private func fact(_ fact: AnalysisFact) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(fact.label, value: fact.displayValue)
                .monospacedDigit()

            if let detail = fact.detail(outOf: group.recorded) {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

}
#endif
