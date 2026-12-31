import SwiftUI

struct HistoryPagingView<Row: Sendable>: View {

    let page: HistoryPage<Row>

    var body: some View {
        if page.hasNewer || page.hasOlder {
            Section {
                HStack {
                    Button("Newer", action: page.newer)
                        .disabled(!page.hasNewer)

                    Spacer()

                    Button("Older", action: page.older)
                        .disabled(!page.hasOlder)
                }
                .buttonStyle(.borderless)
                .disabled(page.loading)
            } footer: {
                Text(page.rangeDescription)
            }
        }
    }

}
