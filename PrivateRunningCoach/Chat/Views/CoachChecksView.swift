#if DEBUG
import SwiftUI
import UniformTypeIdentifiers

struct CoachChecksView: View {

    private struct ReportFile: FileDocument {

        static var readableContentTypes: [UTType] { [.json] }

        let report: CoachChecks.Report

        init(_ report: CoachChecks.Report) {
            self.report = report
        }

        init(configuration: ReadConfiguration) throws {
            throw CocoaError(.fileReadUnsupportedScheme)
        }

        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return try FileWrapper(regularFileWithContents: encoder.encode(report))
        }

    }

    @State private var exporting = false
    @State private var saveFailed = false

    let chat: ChatViewModel

    var body: some View {
        if let status = chat.checkStatus {
            ProgressView(status)

            Button("Stop", role: .cancel, action: chat.stop)
                .disabled(chat.stopping)
        } else {
            Menu("Run coach checks", systemImage: "checklist") {
                Button("Short synthetic conversation") { chat.runChecks(.smoke) }

                Button("Routing only · 104 questions") { chat.runChecks(.routing) }
            }
            .disabled(chat.loaded == nil || chat.busy)

            if chat.loaded == nil {
                Text("Load Qwen in chat to run synthetic checks.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let report = chat.checkReport {
                Text(report.score)
                    .font(.footnote)

                Button("Save synthetic report", systemImage: "square.and.arrow.up") {
                    saveFailed = false
                    exporting = true
                }
                .fileExporter(
                    isPresented: $exporting, document: ReportFile(report), contentType: .json,
                    defaultFilename: "coach-checks"
                ) { result in
                    if case .failure = result { saveFailed = true }
                }

                if saveFailed {
                    Text("Couldn’t save the report. Try another location.")
                        .font(.footnote)
                }
            }
        }
    }

}
#endif
