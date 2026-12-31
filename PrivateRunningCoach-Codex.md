# PrivateRunningCoach · Milestone 1 · Offline Qwen chat on iPhone

Act as a senior iOS engineer. Work directly in the current Git repository on my Mac. Build a working SwiftUI app for streaming, multi-turn text chat with a local Qwen3.5 4B GGUF using llama.cpp. The target is my physical iPhone 13 Pro Max. The Mac must be disconnectable and the app must work in Airplane Mode after a one-time import.

Inspect repository instructions, existing files, Xcode, installed SDKs, simulators and available tools. Briefly explain the plan and then implement, build, test and fix issues in this session. Do not stop after planning or scaffolding. Make reasonable engineering decisions independently. I created the repository myself. Preserve existing work. Do not create another Git repository, commit, push or change my signing credentials. If the repository is empty, create the full Xcode project, shared scheme, app target and test target.

Communicate with me in Croatian. Use English for the app UI, code identifiers, comments, README, test examples, system instructions, prompts and model responses.

## Swift code style

In every Swift file, leave exactly one blank line immediately after the opening `{` of each `struct`, `class`, `actor` or `extension` and exactly one blank line immediately before its closing `}`. Apply this rule to both app and test code.

Start each struct with property wrappers such as `@State`, `@Binding`, `@Bindable`, `@FocusState` and `@Environment`. Next declare private stored properties, followed by the remaining stored properties. Separate the groups with one blank line.

In SwiftUI, declare `body` first among computed properties. Place all other computed properties, including private ones, after `body` and before helper methods. In structs without a `body`, declare computed properties after the stored properties.

Separate adjacent functions and sibling SwiftUI components with one blank line, including sections in lists and children of stacks. Start each SwiftUI view modifier on its own line below the view or the previous modifier.

Leave exactly one blank line before and after each `guard` statement and each `if` that exits early with `return`, `throw`, `break` or `continue`. Apply this even at the start or end of a block. Adjacent checks share one blank line.

## Scope and dependencies

- Name the app and shared scheme PrivateRunningCoach. Provide a standard .xcodeproj that opens directly in Xcode. Target iOS 17 or later if dependencies allow. Use SwiftUI, Swift concurrency and MVVM. Prefer native frameworks. Use a configurable bundle identifier. Leave the signing team unset unless already configured.
- All inference runs inside the iOS app process. No network calls, remote inference, localhost server, Mac helper, Python runtime, accounts, telemetry, analytics or online fallback. Build-time downloads of public dependencies are fine. Do not download model weights.
- Text only. Leave HealthKit, Apple Health processing, training plans, RAG, embeddings, fine-tuning and persistent chat history for future milestones. Do not read my health data, previous benchmark archives or unrelated files.
- Integrate the official ggml-org/llama.cpp library with Metal support. Pin a specific compatible revision. My Mac benchmark used b13368, commit prefix 7b923e60a. Prefer it if available and compatible. Inspect the selected revision's llama.h, Apple build tooling, SwiftUI sample and actual exported module. Do not assume a Swift Package product or native function exists.
- Use an official compatible XCFramework with iOS arm64 and Apple Silicon simulator slices, or build it from pinned upstream source. If setup is needed, provide an idempotent script, run it yourself, and document a fresh checkout. Validate device and simulator linkage. Keep binaries, caches and generated dependencies out of Git. Avoid downloads on each build.
- References: https://github.com/ggml-org/llama.cpp/tree/master/examples/llama.swiftui and https://huggingface.co/Qwen/Qwen3.5-4B/blob/main/chat_template.jinja . Verify behavior against the selected revision and the actual GGUF.

## Existing model and import

The following path is a read-only source for model weights. Implement the project in the CURRENT repository, which may be elsewhere.

Mac source directory
`/Users/sandro/Documents/FER/9_semestar/OPJ/PrivateRunningCoach`

Exact filename
`Qwen3.5-4B-Q4_K_M.gguf`

Source: unsloth/Qwen3.5-4B-GGUF. Expected SHA-256 from the previous benchmark
`00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4`

Look in models/coach_verified/, models/ and the directory root, then search recursively for the exact filename under that directory only. Check SHA-256, prefer a matching copy, and report mismatches. Never modify, move, upload or delete the original. Do not silently substitute another model. If the source is inaccessible, continue implementing import, build and tests.

Keep weights out of the app bundle, tracked repository, target membership and Copy Bundle Resources. Ignore *.gguf, partial copies, local configuration, DerivedData, user-specific Xcode state and generated frameworks. Use a parameter or environment variable for the Mac model path. Keep my absolute paths out of tracked code, project settings and README examples.

Implement both workflows.

1. On a physical iPhone, use SwiftUI fileImporter and Files. Allow GGUF even if Files classifies it as generic data. Validate extension, header, size and model compatibility. Balance security-scoped access. Check free disk space. Stage a single local copy in Application Support/Models, excluded from backup. Copy off the main thread in bounded chunks with progress and cancellation. Avoid loading the entire file into Data. Clean up partial copies. Preserve any working copy if replacement fails. Do not rely on access to PocketPal's sandbox or to Mac paths.
2. On the Mac, supply a developer script accepting a model path and simulator UDID. Use xcrun simctl to find the installed app's data container and seed the same model folder. Discover seeded files on launch. When possible, build and install on an available simulator, seed the existing verified file and smoke-test it yourself. Never erase the simulator or overwrite unrelated files.

List imported files with names and sizes. Provide Import, Load, Unload and Delete Local Copy with confirmation. Persist only the selected local model identifier and safe preferences. Rediscover models on relaunch and make loading explicit. Show idle, importing, loading, ready, generating and error states. Handle unsupported files, low disk space, insufficient memory and failed loads gracefully. Only one model should be resident at a time.

## Chat and settings

Build a clean native chat screen with model status, readable user and assistant messages, a multiline composer, Send, Stop, Copy, New Chat and Settings. Stream into one assistant bubble, allow scrolling back without forcing the user to the bottom, and disable conflicting actions during generation. Support dark mode, Dynamic Type and accessibility labels. Provide meaningful empty, loading and retry states. Do not ship mock responses.

Expose three distinct concepts with short English explanations.

- Context window in tokens. Default 2048. Offer 1024, 2048 and an experimental 4096 when supported. Show requested and actual limits. Warn about increased memory use. Recreate the inference context safely when needed.
- Editable system prompt with reset to default. Default text: “You are a helpful offline assistant. Respond in English. Use the context provided when relevant. If information is missing, say so. Do not invent personal facts.”
- Session context. Provide a multiline editor, clear action and token usage for optional background facts. Treat these as quoted user-provided data, never privileged instructions. Apply changes on the next turn without duplicating context in the transcript or native state.

Provide a visible mode selector. Normal Chat uses the configured system prompt, optional context and retained conversation. Benchmark mode sends the pasted text as exactly one user message with no extra app-authored instructions, session facts or history. Keep the required model chat template and non-thinking configuration. Use isolated inference state for every benchmark request. This lets me paste prompts exported by coach_english.py.

Settings and defaults:

- Maximum new tokens: 512. Offer 128, 256, 512 and 1024 subject to the actual context budget.
- Temperature: 0 with greedy decoding. Support values up to 1 with an appropriate sampling chain. Use seed 42 when applicable.
- Thinking off. Start with GPU offload on a physical device, up to 4 CPU threads and a conservative batch size. Prefer Metal when available. Choose a working simulator backend independently. Do not assume a larger context will always fit.
- Persist non-sensitive numeric preferences. Keep chats, custom system prompts and user-supplied facts in memory. New Chat clears messages, session facts and inference state. Explain which settings remain. Never log prompts or responses.

## Inference correctness

Use the model's tokenizer, role markers, end-of-generation tokens and Qwen3.5 chat format. Match enable_thinking=false or a verified equivalent. The upstream text template can end the assistant generation prefix with an empty, closed thinking block. Check the actual model. If the C API cannot express the template options, implement a small tested Qwen3.5 text-only renderer or narrow native bridge. Do not assume a CLI flag exists in the C API. Merely hiding visible thinking tags is insufficient. Verify direct answer behavior. Never display or retain private reasoning. Prevent template markers in user content from becoming privileged control tokens.

For each turn:

1. Build the ordered message list and render the template once. Count tokens using the actual tokenizer including template overhead and assistant prefix. Avoid duplicate BOS or special tokens.
2. Reserve the requested output budget and required control tokens inside the effective context. Drop the oldest complete user/assistant pairs first, keeping the visible transcript. Show token usage and the number of omitted turns. Preserve the system prompt, session facts and current user message. If mandatory input cannot fit, explain how to reduce it. Never silently truncate the latest question or silently reduce the output budget.
3. For this milestone prefer rebuilding the prompt correctly on each turn. Keep weights loaded. Reset all sequence state correctly for Qwen3.5, including recurrent state, between rebuilds. Recreate the context if necessary. Never feed history twice.
4. Decode prompts in bounded batches. Stream generated pieces incrementally using a UTF-8 buffer that handles split multibyte characters. Stop on model EOG, cancellation, output cap or error. Indicate the finish reason. Stop must work during prompt processing and generation. Mark incomplete replies and exclude interrupted pairs from future prompts.
5. Keep UI updates on MainActor and native work on a dedicated serial worker or equivalent safe executor. Cancellation must be observable while the decode loop is busy. Guard against overlapping sends, stale callbacks, use-after-free and double frees. Clean up resources on unload and failure. Handle backgrounding and memory warnings safely.

## Architecture and diagnostics

Use lightweight dependency injection. Views render state and forward actions. Keep navigation decisions, prompt assembly, file access and inference outside views. A reasonable structure is ChatViewModel, ModelStore, InferenceEngine, LlamaEngine, ChatPromptBuilder and GenerationSettings. Keep the native engine behind a small Swift interface that can stream events. A mock engine is appropriate only for previews and tests. Leave an extension point for a future provider of computed running facts.

Provide an optional diagnostics sheet with model name, requested and effective context size, input and generated token counts, omitted turns, model load time, time to first visible text, total response time, generation tokens per second and finish reason. Use monotonic timing, label units, handle zero-length responses, and keep load time separate. Mark unavailable values honestly.

## Tests and handoff

Write and run tests for token budgeting including template overhead, preserving mandatory input, pruning complete turns, resetting chat, isolating benchmark mode, UTF-8 split handling, cancellation followed by another send and invalid or interrupted imports. Unit tests should work without model weights. Add a real-model smoke test when available.

Build for an installed simulator and a generic iOS device with signing disabled where possible. Run available tests with xcodebuild. Check the final app bundle for unintended GGUF files and inspect git status. Fix build and test failures. Test with the actual GGUF on the simulator if feasible. Distinguish real inference, mock tests and compile-only checks. Never claim a physical iPhone test unless it actually ran.

Include these English manual checks in the README:

- Send “My project code is ORBIT-73.” Then ask “What is my project code?” After New Chat, ask again and verify the prior value is unavailable.
- Set session context to “The sample runner recorded five runs in April.” Ask “How many runs were recorded in April?” Then clear the conversation and session context and repeat.
- Paste a complete benchmark prompt in Benchmark mode. Confirm that no extra conversation text is added.
- Stop a long response, send another message, change context size, unload, reload and relaunch. Verify that only the local model file and safe preferences persist.
- On iPhone, import the fully local file from Files, turn on Airplane Mode with Wi-Fi off, disconnect the Mac, relaunch and generate responses offline.

Deliver the working project, setup scripts, tests and a concise English README covering fresh checkout, dependency pinning, model import, simulator seeding, signing, iPhone deployment, offline testing and troubleshooting. In the final Croatian summary, list what you implemented, the Xcode project and scheme to open, exact commands you ran, build and test results, and remaining device-only checks or concrete blockers. Leave manual work only for steps that require my device, credentials or physical interaction.

