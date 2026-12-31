# PrivateRunningCoach

Browse Apple Health exports and chat with Qwen3.5 4B offline on iPhone. Health Data works without a model and never shares imported data with chat.

## Run the app

Use an Apple Silicon Mac with Xcode and an iOS Simulator runtime. Setup requires CMake 3.28+ or Python 3 with pip. Run these commands from the repository root.

```sh
Scripts/setup-llama.sh
open PrivateRunningCoach.xcodeproj
```

Initial setup downloads llama.cpp b13368 and ZIPFoundation 0.9.21. Select the **PrivateRunningCoach** scheme and a simulator in Xcode, then press **⌘R**.

**On iPhone (iOS 17+)**, set a unique `APP_BUNDLE_ID` in `Local.xcconfig`. Choose your team under **Signing & Capabilities**, select the connected iPhone and press **⌘R**.

## Health Data

1. In Apple Health, open your profile, choose **Export All Health Data** and save the ZIP under **On My iPhone**.
2. Tap the heart in the app, choose a period and tap **Import Apple Health Data**. Select the ZIP or XML and keep the app open.
3. Browse **Workouts**, **Daily Metrics** and **Import Quality**. Use **Replace Import** with a fresh export to see new workouts.

Importing unloads Qwen to free memory. **Delete Health Data** removes the local summaries and leaves the original export intact.

<details>
<summary>Calculations and import limits</summary>

- Dates use Europe/Zagreb and exclude the export day. A dash means the measurement is unavailable.
- Pace uses active time per kilometre. Overlapping sleep intervals count once, from noon to noon.
- For daily measurements other than sleep, the app picks the source with the most distinct samples per metric. This approximation can differ from Apple Health.
- Imports support up to 8 GiB each for the input and expanded XML, 50,000 ZIP entries and 32 path components.

</details>

## Offline chat

Save your existing Unsloth `Qwen3.5-4B-Q4_K_M.gguf` under **On My iPhone**. Leave 3 GB free for the app’s copy. Tap **Import Model → Import from Files**, select the file, then tap **Load**.

**Normal Chat** uses conversation history and optional session context. **Benchmark** sends only the pasted prompt. If memory runs low, try a 1,024-token context.

## Tests

Press **⌘U** in Xcode. Model tests skip automatically when the GGUF is absent.

<details>
<summary>Use the local model in Simulator</summary>

Run the app once in Simulator. If you changed the bundle ID, run `export BUNDLE_ID=your.bundle.id` first. Use your file path and simulator ID below, then relaunch the app.

```sh
xcrun simctl list devices booted
Scripts/seed-simulator.sh "/path/to/Qwen3.5-4B-Q4_K_M.gguf" "SIMULATOR-UDID"
```

</details>

<details>
<summary>Quick iPhone checks</summary>

- Disconnect the Mac, enable Airplane Mode and turn off Wi-Fi. Import a local export, relaunch and verify the summaries.
- Cancel a replacement and verify the old data remains. Replace it, delete the summaries, then reload Qwen and send a message offline.
- Send “My project code is ORBIT-73.” Ask “What is my project code?” Repeat after **New Chat** to check that the code was cleared.
- Set session context to “The sample runner recorded five runs in April.” Ask “How many runs were recorded in April?” Clear the chat and context, then repeat. Verify **Benchmark** ignores both.
- Stop a reply, send another message, change context size, unload, reload and relaunch. Check that the model file and preferences persist and the transcript clears.

For the Python prototype, use the same export, **6 months** and **Europe/Zagreb**. Compare **Running coverage** and **Import Quality** with `coverage` and `summary.days_measured` in `athlete_profile.json`.

</details>
