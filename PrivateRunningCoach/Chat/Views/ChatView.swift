import SwiftUI

struct ChatView: View {

    @Bindable var chat: ChatViewModel
    @FocusState private var composing: Bool

    let openHealth: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Mode", selection: Binding(get: { chat.mode }, set: { chat.changeMode($0) })) {
                    ForEach(ChatMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(chat.busy)
                .padding()

                if chat.mode == .benchmark {
                    Text("Each prompt runs alone, without instructions, history or session facts.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                }

                if chat.turns.isEmpty {
                    WelcomeView(chat: chat)
                } else {
                    Transcript(chat: chat)
                }

                ErrorBanner(chat: chat)

                composer
            }
            .navigationTitle("Private Running Coach")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .confirmationDialog("New Chat", isPresented: $chat.confirmingReset) {
                Button("New Chat", role: .destructive, action: chat.newChat)
            } message: {
                Text(
                    "Clear both conversations, drafts and session facts? Your local model, system prompt and generation settings stay."
                )
            }
            .sheet(item: $chat.sheet) { sheet in
                NavigationStack {
                    Group {
                        switch sheet {
                        case .models: ModelsView(chat: chat)
                        case .settings: SettingsView(chat: chat)
                        case .diagnostics: DiagnosticsView(chat: chat)
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { chat.sheet = nil }
                                .disabled(chat.activity == .importing)
                        }
                    }
                }
                .interactiveDismissDisabled(chat.activity == .importing)
            }
        }
    }

}

private extension ChatView {

    @ToolbarContentBuilder var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("New Chat", systemImage: "square.and.pencil") {
                chat.confirmingReset = true
            }
            .disabled(chat.busy)

            Button("Health Data", systemImage: "heart.text.square", action: openHealth)
                .disabled(chat.busy)
        }

        ToolbarItem(placement: .principal) {
            Button {
                chat.present(.models)
            } label: {
                VStack(spacing: 1) {
                    HStack(spacing: 4) {
                        Text("Private Coach")
                            .font(.headline)

                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                    }

                    HStack(spacing: 5) {
                        Circle()
                            .fill(chat.loaded == nil ? Color.secondary : Color.accentColor)
                            .frame(width: 6, height: 6)

                        Text(chat.status + (chat.loaded == nil ? "" : " · Qwen3.5 4B"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .foregroundStyle(.primary)
            }
            .accessibilityLabel("Local models, \(chat.status)")
            .disabled(chat.busy)
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Diagnostics", systemImage: "chart.bar.xaxis") { chat.present(.diagnostics) }
                .disabled(chat.busy)

            Button("Settings", systemImage: "slider.horizontal.3") { chat.present(.settings) }
                .disabled(chat.busy)
        }
    }

    var composer: some View {
        VStack(spacing: 8) {
            if let usage = chat.metrics.usage {
                Button {
                    chat.present(.diagnostics)
                } label: {
                    Text("\(usage.input) input · \(usage.omitted) turns omitted")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .disabled(chat.busy)
            }

            if chat.loaded == nil, !chat.turns.isEmpty, let file = chat.selected {
                Button(chat.busy ? chat.status : "Load \(file.id)") { chat.load(file) }
                    .font(.subheadline)
                    .disabled(chat.busy)
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    chat.mode == .normal ? "Message Qwen" : "Paste a benchmark prompt",
                    text: $chat.draft, axis: .vertical
                )
                .focused($composing)
                .lineLimit(1...7)
                .autocorrectionDisabled()
                .padding(.leading, 14)
                .padding(.vertical, 11)
                .disabled(chat.busy || chat.loaded == nil)

                if chat.activity == .generating {
                    Button("Stop", systemImage: "stop.circle.fill", action: chat.stop)
                        .disabled(chat.stopping)
                        .foregroundStyle(.red)
                } else {
                    Button("Send", systemImage: "arrow.up.circle.fill") {
                        composing = false
                        chat.send()
                    }
                    .disabled(!chat.canSend)
                }
            }
            .labelStyle(.iconOnly)
            .imageScale(.large)
            .buttonStyle(ComposerButtonStyle())
            .padding(4)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 26))
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

}
