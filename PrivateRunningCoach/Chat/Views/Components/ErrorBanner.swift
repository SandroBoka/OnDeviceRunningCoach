import SwiftUI

struct ErrorBanner: View {

    let chat: ChatViewModel

    var body: some View {
        if let message = chat.errorMessage {
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)

                Text(message)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button("Dismiss", systemImage: "xmark.circle.fill") { chat.errorMessage = nil }
                    .labelStyle(.iconOnly)
            }
            .padding()
        }
    }

}
