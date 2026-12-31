import SwiftUI

struct Transcript: View {

    @State private var following = true

    private let bottom = "end"

    let chat: ChatViewModel

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 20) {
                    ForEach(chat.turns) { turn in
                        bubble(turn.question, user: true)

                        VStack(alignment: .leading, spacing: 6) {
                            if !turn.answer.isEmpty {
                                bubble(turn.answer, user: false)
                            } else if turn.finish == nil {
                                ProgressView(
                                    chat.healthEnabled
                                        ? chat.status
                                        : chat.metrics.usage == nil ? "Preparing…" : "Processing prompt…"
                                )
                                .font(.footnote)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            if let data = turn.dataUsed {
                                DisclosureGroup("Data used") {
                                    Text(verbatim: data)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.top, 4)
                                }
                                .font(.subheadline)
                                .padding(.horizontal, 12)
                            }

                            if let reason = turn.finish, !chat.healthEnabled || !turn.complete {
                                HStack {
                                    Text(turn.complete ? reason.rawValue : "\(reason.rawValue) · Incomplete")
                                        .foregroundStyle(.secondary)

                                    if !turn.complete {
                                        Button("Edit & Retry") { chat.retry(turn) }
                                            .disabled(chat.busy || !chat.draft.isEmpty)
                                    }

                                    Spacer()
                                }
                                .font(.caption)
                            }
                        }
                    }

                    Color.clear
                        .frame(height: 1)
                        .id(bottom)
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(
                DragGesture()
                    .onChanged { _ in following = false }
            )
            .onChange(of: chat.turns.last?.id, initial: true) { _, _ in
                following = true
                reader.scrollTo(bottom, anchor: .bottom)
            }
            .onChange(of: chat.turns.last?.answer) { _, _ in
                if following { reader.scrollTo(bottom, anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !following {
                    Button("Jump to latest", systemImage: "arrow.down") {
                        following = true
                        reader.scrollTo(bottom, anchor: .bottom)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .padding()
                }
            }
        }
    }

    private func bubble(_ text: String, user: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(user ? "You" : chat.healthEnabled ? "Coach" : "Qwen")
                    .font(.caption.bold())

                if !chat.healthEnabled {
                    Button("Copy", systemImage: "doc.on.doc") { chat.copy(text) }
                        .labelStyle(.iconOnly)
                        .font(.footnote)
                        .accessibilityLabel(user ? "Copy question" : "Copy reply")
                }
            }

            if chat.healthEnabled {
                Text(verbatim: text)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(verbatim: text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(
            user ? Color.accentColor.opacity(0.13) : Color(.secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: 19)
        )
        .padding(user ? .leading : .trailing, 28)
        .frame(maxWidth: .infinity, alignment: user ? .trailing : .leading)
    }

}
