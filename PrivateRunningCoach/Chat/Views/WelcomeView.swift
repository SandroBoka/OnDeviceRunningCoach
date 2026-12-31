import SwiftUI

struct WelcomeView: View {

    let chat: ChatViewModel

    var body: some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "figure.run")
                        .font(.system(size: 48, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 100, height: 100)
                        .background(Color.accentColor.opacity(0.1), in: Circle())
                        .accessibilityHidden(true)

                    Text(title)
                        .font(.title2.bold())

                    Text(detail)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if chat.busy {
                        ProgressView(chat.status)

                        if chat.activity == .loading {
                            Button("Cancel", action: chat.stop)
                                .disabled(chat.stopping)
                        }
                    } else if let file = chat.selected, chat.loaded == nil {
                        Button("Load Model", systemImage: "play.fill") { chat.load(file) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    } else if chat.loaded == nil {
                        Button("Import Model", systemImage: "folder.badge.plus") { chat.present(.models) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    } else if chat.mode == .normal && !chat.healthEnabled {
                        Button("Add session context", systemImage: "note.text") { chat.present(.settings) }
                            .buttonStyle(.bordered)
                    }

                    Label("On device only", systemImage: "lock.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 10)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var title: String {

        if chat.healthEnabled && chat.loaded != nil { return "Ask about your training" }

        if chat.loaded != nil { return chat.mode == .normal ? "Start a conversation" : "Run a benchmark" }

        return chat.selected == nil ? "Private Running Coach" : "Qwen3.5 4B"
    }

    private var detail: String {

        if chat.healthEnabled && chat.loaded != nil {
            return
                "Try “How did my last run compare with similar runs?” Only selected summaries go to the local model. Turning this off clears this conversation and restores ordinary chat."
        }

        if chat.loaded != nil {
            return chat.mode == .normal
                ? "Ask a question or add background facts for this chat. Messages stay in memory."
                : "Paste your full prompt below. Thinking is off."
        }

        if let file = chat.selected {
            return "\(file.id)\n\(file.bytes.formatted(.byteCount(style: .file))) on this device"
        }

        return "Import Qwen3.5 4B from Files once to chat offline. Your conversations stay on this device."
    }

}
