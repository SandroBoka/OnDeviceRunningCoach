# PrivateRunningCoach

An iPhone text chat for the verified Qwen3.5 4B Q4_K_M GGUF. SwiftUI and llama.cpp run in one app process on iOS 17 or later. No account, server, network requests or runtime downloads. This milestone has no HealthKit access or training-plan features.

## Fresh checkout

Use an Apple Silicon Mac with full Xcode selected and an iOS Simulator runtime installed. Tested with Xcode 26.4.1 and Swift 6.3.1. Install CMake 3.28 or later, or have Python 3 and pip available for a checkout-local build tool.

```sh
Scripts/setup-llama.sh
open PrivateRunningCoach.xcodeproj
```

Select the **PrivateRunningCoach** shared scheme. The setup script verifies a pinned source archive and uses the upstream Apple build script to create an arm64 device and simulator XCFramework with embedded Metal support in `.build/`. The [b13368 release](https://github.com/ggml-org/llama.cpp/releases/tag/b13368) omits the simulator slice. Both builds use [7b923e60af99239b876f33c192b736623ab573cf](https://github.com/ggml-org/llama.cpp/tree/7b923e60af99239b876f33c192b736623ab573cf). Setup can take several minutes. Repeating it reuses verified build artifacts. Xcode builds need no download. The script never obtains weights.

## Deploy to iPhone

1. Set a unique identifier in an ignored `Local.xcconfig`, for example `APP_BUNDLE_ID = com.example.myprivatecoach`. Select your team under the app target's Signing & Capabilities. The project leaves the team unset.
2. Connect and trust the iPhone, enable Developer Mode if prompted, select the device in Xcode and run. Use Release for performance checks.
3. Transfer your existing **Qwen3.5-4B-Q4_K_M.gguf** to Files. Make sure the file is fully local. Tap **Import Model → Import from Files**, select the file and wait for verification. Keep about 3 GB free in addition to the source file.
4. Tap **Load**. The model menu at the top of the chat lists local copies, sizes, Load, Unload and Delete Local Copy. Unload before replacing or deleting. Delete only affects the app's copy.

The supported [Unsloth model](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF) is 2,740,937,888 bytes with SHA-256 `00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4`. Import streams into a temporary file, verifies the digest and atomically publishes it under Application Support/Models, excluded from backup. Loading rechecks the digest, including for simulator copies. A model is never bundled.

## Simulator and tests

Run the following from the repository root. Set `UDID` to an available iPhone and `MODEL_PATH` to your existing local file. If you changed the identifier, export the same `BUNDLE_ID` for the seed script.

```sh
xcrun simctl list devices available
export UDID='YOUR-SIMULATOR-UDID'
export MODEL_PATH="$HOME/Models/Qwen3.5-4B-Q4_K_M.gguf"
export BUNDLE_ID=org.example.PrivateRunningCoach
xcrun simctl bootstatus "$UDID" -b

project_args=(-project PrivateRunningCoach.xcodeproj -scheme PrivateRunningCoach)
sim_args=(-derivedDataPath .build/DerivedData -configuration Debug -destination "platform=iOS Simulator,id=$UDID")
xcodebuild "${project_args[@]}" "${sim_args[@]}" build
xcrun simctl install "$UDID" .build/DerivedData/Build/Products/Debug-iphonesimulator/PrivateRunningCoach.app
Scripts/seed-simulator.sh "$MODEL_PATH" "$UDID"
xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE_ID"
xcodebuild "${project_args[@]}" "${sim_args[@]}" -parallel-testing-enabled NO test
xcodebuild "${project_args[@]}" -derivedDataPath .build/DeviceData -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

Seeding verifies the file before and after copying and refuses to replace a different file. Relaunch after seeding. Real-model tests use the installed app's container and skip when the named model is absent. To run only weight-free tests, add `-skip-testing:PrivateRunningCoachTests/RealModelTests` to the test command. Keep parallel testing off to avoid clones with empty containers.

The SwiftUI screens forward actions to `ChatViewModel`. The `ModelStore` actor owns file operations. `ChatPromptBuilder` owns the text template and pruning. `LlamaEngine` serializes native work behind `InferenceEngine`. Use `xcrun swift-format lint --strict -r PrivateRunningCoach PrivateRunningCoachTests` to check formatting.

## Chat behavior

- Normal Chat rebuilds the prompt using completed turns and the current system prompt. Session facts are quoted once as user data. The window includes template tokens, the full output allowance and one end token. Oldest complete pairs drop first. Stopped, failed and capped replies stay visible but are excluded from subsequent prompts.
- Benchmark sends a single user message per request. It follows the GGUF's [Qwen text template](https://huggingface.co/Qwen/Qwen3.5-4B/blob/main/chat_template.jinja), including outer whitespace trimming and the closed `<think>\n\n</think>\n\n` assistant prefix. The model and tokenizer stay resident. Every turn discards its native context, including recurrent state.
- Start at 2,048 context tokens, 512 new tokens and temperature 0 (greedy). Positive temperatures use top-k, top-p and seed 42. The app prefers Metal on iPhone, CPU on Simulator, up to four CPU threads and 32-token batches.
- New Chat clears both transcripts, drafts and session context. The custom system prompt remains in memory. Relaunch retains only local models, the selected filename and numeric preferences. Backgrounding or memory pressure stops active work and releases the model. Load again to continue.
- Diagnostics reports timings, context size, omitted turns, token counts and the finish reason. Loading includes verification. An unavailable measurement appears as a dash.

## Manual checks

1. Send “My project code is ORBIT-73.” Then ask “What is my project code?” After New Chat, ask again and verify the prior value is unavailable.
2. Set session context to “The sample runner recorded five runs in April.” Ask “How many runs were recorded in April?” Then clear the conversation and session context and repeat.
3. Paste a complete benchmark prompt in Benchmark mode. Confirm that no extra conversation text is added.
4. Stop a long response, send another message, change context size, unload, reload and relaunch. Verify that only the local model file and safe preferences persist.
5. On iPhone, import the fully local file from Files, turn on Airplane Mode with Wi-Fi off, disconnect the Mac, relaunch and generate responses offline.

## Troubleshooting

If Xcode cannot find `llama`, run the setup script before opening the project. If a copy fails, check space, the exact file and its hash. If loading fails or iOS terminates the app, close other memory-intensive apps, choose 1,024 context tokens and lower the output cap. The 4,096 window is experimental. A simulator cannot establish an iPhone's available memory or Metal performance. For a budget error, reduce input or maximum new tokens and use **Edit & Retry**.
