import SwiftUI
import UniformTypeIdentifiers

struct ModelsView: View {

    @Bindable var chat: ChatViewModel

    var body: some View {
        List {
            Section {
                Button("Import from Files", systemImage: "square.and.arrow.down") {
                    chat.choosingFile = true
                }
                .disabled(chat.busy || chat.loaded != nil)

                if chat.activity == .importing {
                    ProgressView(value: chat.progress) {
                        Text(chat.status)
                    } currentValueLabel: {
                        Text(chat.progress.formatted(.percent))
                    }
                } else if chat.busy {
                    ProgressView(chat.status)
                }

                if chat.activity == .importing || chat.activity == .loading {
                    Button("Cancel", role: .cancel, action: chat.stop)
                        .disabled(chat.stopping)
                }
            } footer: {
                Text(
                    "Choose the fully downloaded Unsloth Qwen3.5-4B-Q4_K_M.gguf. The app verifies the file and keeps one local copy outside backups. Unload before importing or deleting."
                )
            }

            if chat.errorMessage != nil { ErrorBanner(chat: chat) }

            Section("On this device") {
                if chat.models.isEmpty {
                    Text("No local models yet.")
                        .foregroundStyle(.secondary)
                }

                ForEach(chat.models) { file in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(file.id)
                            .font(.headline)

                        Text(file.bytes.formatted(.byteCount(style: .file)))
                            .foregroundStyle(.secondary)

                        if chat.loaded?.name == file.id {
                            Button("Unload", systemImage: "eject", action: chat.unload)
                        } else {
                            Button("Load", systemImage: "play.fill") { chat.load(file) }
                                .disabled(chat.loaded != nil)

                            Button("Delete Local Copy", systemImage: "trash", role: .destructive) {
                                chat.pendingDeletion = file
                            }
                            .disabled(chat.loaded != nil)
                        }
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 6)
                    .disabled(chat.busy)
                }
            }
        }
        .navigationTitle("Local Models")
        .fileImporter(isPresented: $chat.choosingFile, allowedContentTypes: [.data]) { result in
            chat.importResult(result)
        }
        .confirmationDialog(
            "Delete Local Copy?",
            isPresented: Binding(
                get: { chat.pendingDeletion != nil },
                set: { if !$0 { chat.pendingDeletion = nil } }
            ), presenting: chat.pendingDeletion
        ) { file in
            Button("Delete Local Copy", role: .destructive) { chat.deleteConfirmed(file) }
        } message: { file in
            Text("Remove \(file.id) from this app? The original in Files will stay intact.")
        }
    }

}
