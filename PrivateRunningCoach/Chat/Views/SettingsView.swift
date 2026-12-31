import SwiftUI

struct SettingsView: View {

    @Bindable var chat: ChatViewModel

    var body: some View {
        Form {
            if chat.errorMessage != nil { ErrorBanner(chat: chat) }

            Section {
                Picker(
                    "Requested tokens",
                    selection: Binding(get: { chat.settings.window }, set: { chat.changeWindow($0) })
                ) {
                    ForEach(GenerationSettings.windows, id: \.self) { size in
                        Text(size == 4096 ? "4096 (experimental)" : String(size))
                            .tag(size)
                    }
                }

                if chat.busy { ProgressView(chat.status) }

                LabeledContent("Actual tokens", value: chat.loaded.map { String($0.context) } ?? "Not loaded")
            } header: {
                Text("Context window")
            } footer: {
                Text(
                    "The window holds instructions, facts, recent turns and your reply. Larger windows need more memory. Changing this recreates the context."
                )
            }

            Section {
                Picker("Maximum new tokens", selection: $chat.settings.maximum) {
                    ForEach(GenerationSettings.outputLimits, id: \.self) { limit in
                        Text(String(limit))
                            .tag(limit)
                            .disabled(limit >= (chat.loaded?.context ?? chat.settings.window))
                    }
                }

                if chat.settings.maximum >= (chat.loaded?.context ?? chat.settings.window) {
                    Text("Choose a lower output limit to leave room for input.")
                        .foregroundStyle(.orange)
                }

                LabeledContent(
                    "Temperature",
                    value: chat.settings.temperature.formatted(.number.precision(.fractionLength(1))))

                Slider(value: $chat.settings.temperature, in: 0...1, step: 0.1) { Text("Temperature") }

                LabeledContent("Thinking", value: "Off")
            } header: {
                Text("Generation")
            } footer: {
                Text(
                    "Zero selects the most likely token. Higher temperatures sample with seed 42. The full output limit is reserved on every turn."
                )
            }

            Section {
                TextEditor(text: $chat.systemPrompt)
                    .frame(minHeight: 128)
                    .accessibilityLabel("System prompt")
                    .autocorrectionDisabled()

                Button("Reset to Default") { chat.systemPrompt = GenerationSettings.defaultPrompt }
            } header: {
                Text("System prompt")
            } footer: {
                Text(
                    "Instructions for Normal Chat. They stay in memory across new chats until you reset them or quit."
                )
            }

            Section {
                TextEditor(text: $chat.facts)
                    .frame(minHeight: 100)
                    .accessibilityLabel("Session context")
                    .autocorrectionDisabled()

                LabeledContent("Fact tokens", value: tokenLabel)

                Button("Clear Session Context", role: .destructive) { chat.facts = "" }
                    .disabled(chat.facts.isEmpty)
            } header: {
                Text("Session context")
            } footer: {
                Text(
                    "Optional background for ordinary chat. New Chat clears these facts. Benchmark ignores both editors. Use Health Data also ignores both editors and uses fixed instructions with selected summaries on this device."
                )
            }
        }
        .navigationTitle("Settings")
        .disabled(chat.busy)
        .task(id: chat.loaded == nil ? nil : chat.facts) { await chat.countFacts() }
    }

    private var tokenLabel: String {

        if chat.facts.isEmpty { return "0" }

        guard chat.loaded != nil else { return "Load to count" }

        return chat.factTokens.map(String.init) ?? "—"
    }

}
