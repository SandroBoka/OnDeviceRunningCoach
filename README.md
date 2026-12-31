# PrivateRunningCoach

An iPhone app with manual Apple Health snapshot import and offline text chat using the verified Qwen3.5 4B Q4_K_M GGUF. Health Data works independently of the model. SwiftUI and llama.cpp run in one app process on iOS 17 or later. No account, server, network requests or runtime downloads. This milestone has no HealthKit access or training-plan features.

## Fresh checkout

Use an Apple Silicon Mac with full Xcode selected and an iOS Simulator runtime installed. Tested with Xcode 26.4.1 and Swift 6.3.1. Install CMake 3.28 or later, or have Python 3 and pip available for a checkout-local build tool.

```sh
Scripts/setup-llama.sh
open PrivateRunningCoach.xcodeproj
```

Select the **PrivateRunningCoach** shared scheme. The setup script verifies a pinned source archive and uses the upstream Apple build script to create an arm64 device and simulator XCFramework with embedded Metal support in `.build/`. The [b13368 release](https://github.com/ggml-org/llama.cpp/releases/tag/b13368) omits the simulator slice. Both builds use [7b923e60af99239b876f33c192b736623ab573cf](https://github.com/ggml-org/llama.cpp/tree/7b923e60af99239b876f33c192b736623ab573cf). Setup can take several minutes. Repeating it reuses verified build artifacts. The script never obtains weights.

On first resolution Xcode needs access to [ZIPFoundation 0.9.21](https://github.com/weichsel/ZIPFoundation/tree/0.9.21), an MIT-licensed Swift package supporting iOS 12 and later. The project pins this exact version and Package.resolved records revision `e7048f0569f0ba37df26f8357f560b9d25e9a284`. Its [license](PrivateRunningCoach/ZIPFoundation-LICENSE.txt) ships with the app. After setup the app operates offline.

## Deploy to iPhone

1. Set a unique identifier in an ignored `Local.xcconfig`, for example `APP_BUNDLE_ID = com.example.myprivatecoach`. Select your team under the app target's Signing & Capabilities. The project leaves the team unset.
2. Connect and trust the iPhone, enable Developer Mode if prompted, select the device in Xcode and run. Use Release for performance checks.
3. Health Data is ready at this point. For chat, transfer your existing **Qwen3.5-4B-Q4_K_M.gguf** to Files. Make sure the file is fully local. Tap **Import Model → Import from Files**, select the file and wait for verification. Keep about 3 GB free in addition to the source file.
4. Tap **Load**. The model menu at the top of the chat lists local copies, sizes, Load, Unload and Delete Local Copy. Unload before replacing or deleting. Delete only affects the app's copy.

The supported [Unsloth model](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF) is 2,740,937,888 bytes with SHA-256 `00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4`. Import streams into a temporary file, verifies the digest and atomically publishes it under Application Support/Models, excluded from backup. Loading rechecks the digest, including for simulator copies. A model is never bundled.

## Project structure

Start at [PrivateRunningCoachApp.swift](PrivateRunningCoach/PrivateRunningCoachApp.swift). It builds both view models, presents Health Data from the chat toolbar and coordinates background and memory events. The Xcode groups follow the directory structure on disk.

| Responsibility | [Chat](PrivateRunningCoach/Chat) | [Health](PrivateRunningCoach/Health) |
| --- | --- | --- |
| `Views` | Conversation, model management, settings and diagnostics | Import, workout and daily lists, details and quality |
| `Views/Components` | Transcript, error banner and composer style | History paging controls |
| `ViewModels` | Chat state, model availability and generation actions | Import state, list filters, date selection and paging |
| `Models` | Requests, turns, settings, model identity and metrics | Workouts, days, reports, periods, progress and errors |
| `Services` | Prompt building and `Inference/` for llama.cpp | File import, XML parsing and aggregation |
| `Persistence` | Local GGUF file management | SwiftData records and the temporary SQLite sample store |
| `Repositories` | — | Snapshot transactions, recovery and summary queries |
| `Utilities` | Incremental UTF-8 decoding and visible text | Calendar, timestamps, unit conversion, display formatting and file checks |

To follow a chat turn, start with [ChatViewModel](PrivateRunningCoach/Chat/ViewModels/ChatViewModel.swift) and [InferenceEngine](PrivateRunningCoach/Chat/Services/Inference/InferenceEngine.swift). To follow a health import, start with [HealthViewModel](PrivateRunningCoach/Health/ViewModels/HealthViewModel.swift), [HealthImportService](PrivateRunningCoach/Health/Services/HealthImportService.swift) and [HealthRepository](PrivateRunningCoach/Health/Repositories/HealthRepository.swift).

The [test target](PrivateRunningCoachTests) mirrors the two features in `Chat/` and `Health/`. The `Fixtures/` directory holds synthetic exports shared by the tests.

## Health Data

Tap the heart icon in the chat toolbar, including on the welcome screen. Health Data works with no model installed. It reads a **manual snapshot**. To see newer workouts, export again from Apple Health and import the new file.

1. In Apple Health, open your profile, choose **Export All Health Data** and save the ZIP in Files. For offline use, save a fully local copy under **On My iPhone**. An uncompressed HealthData XML is also supported.
2. Select **3 months**, **6 months** (default), **12 months** or **All history** and tap **Import Apple Health Data**. The export day is excluded because it may be incomplete. Choose one file and keep the app open. The importer shows stages, byte or summary progress where known, and processed counts. The file picker can be dismissed safely.
3. **Workouts** opens newest first. Filter by sport and open a workout to see active and elapsed time, measurements, preceding sleep, overlap and sample-derived fields. **Daily Metrics** has a date selector, source warnings and links to the day's workouts. Both lists fetch up to 50 summaries per page. **Import Quality** shows aggregate coverage, skipped records, unsupported units by metric, VO₂ max counts, duplicate counts and overlap flags.
4. **Replace Import** requires confirmation. A successful replacement switches the whole snapshot, including the selected period. Cancellation, invalid data or an empty result keeps the previous snapshot. Use **Retry** after checking the file and available storage.
5. **Delete Health Data** has a separate confirmation and removes all local snapshots and staging data. The original file in Files, installed model, chat and settings stay intact.

Import waits for chat activity to finish. If Qwen is loaded, the confirmation explains that selecting a file will unload it to free memory. Reload it to continue the existing conversation. Backgrounding or a memory warning cancels an ongoing import. Interrupted work is discarded on relaunch.

### Calculation rules

- All times use absolute instants from offset-aware timestamps and Gregorian dates in **Europe/Zagreb**. The exclusive stop is local midnight on the export date. Subtract the chosen number of calendar months, clamping month ends. For a synthetic export dated 2026-12-30, six months includes 2026-06-30 through 2026-12-29, or 183 daily rows. All history starts on the day of the earliest supported valid observation before the stop. Days without measurements are retained. **A missing record says nothing about inactivity.** A dash means unavailable.
- Assign workouts and measurements to their local start day. Workouts need a positive span ending no later than the stop. A reported active duration exceeding elapsed time by more than two seconds is flagged and omitted. Unknown duration and indoor status stay unknown. A valid sport-specific distance sum takes precedence over legacy distance. Statistics take priority over sample estimates.
- Merge duplicate workouts by sport and exact start and end instants. Keep the most complete, then the first on a tie. Flag both members of same-sport overlaps. Adjacent endpoints are allowed. Running distance requires positive distances and no overlaps for every run. Distance coverage counts only eligible runs. Weighted pace divides summed active seconds by summed km for eligible runs with active time. Display rounds to the nearest second, including minute carry. A synthetic 4.8 km in 28 active minutes with 30 elapsed minutes gives **5:50/km**.
- Missing mean or maximum HR, running speed or power can use distinct samples from the same source starting at or after workout start and strictly before its end. These estimates can include pauses. Without a source name there is no fallback. Running HR coverage uses average HR.
- Group samples transiently by source name and device model. Deduplicate identical normalized samples within a source by start and value, including end for additive measurements. Per metric and day, use the source with the most distinct samples, then the first encountered on a tie. Flag other sources. This approximates the Python prototype and can differ from Apple's own source priorities. Watch and phone totals are never added together.
- Add steps, active energy (kcal) and walking/running distance (km), preserving recorded zeroes. Compute sample means for HR (bpm), running speed (km/h) and power (W), plus maximum HR. Use medians for resting HR, HRV SDNN (ms) and relative VO₂ max (mL/kg/min). The importer handles common metric and imperial variants, kJ, HRV in seconds and relative VO₂ forms including mL/kg*min and mL/(kg·min). Absolute mL/min, invalid values and unsupported units are skipped individually. VO₂ diagnostics count valid measurements before deduplication.
- Union Asleep, AsleepUnspecified, Core, Deep and REM across sources. Ignore Awake and InBed. Clip to the previous local noon through the current noon, including earlier intervals intersecting the first window. Preceding sleep ends at the earlier of workout start and noon. Actual seconds account for daylight saving time. Overlapping 23:00–06:00 and 01:00–04:00 intervals give seven hours on a normal night and 6.5 hours for a 05:30 workout. Days with sleep and runs with preceding sleep are separate counts.

### Storage, privacy and limits

- The main-actor `HealthViewModel` uses `HealthRepositoryProtocol` and a small `ModelLifecycle` interface. `HealthImportService` prepares summaries inside a transaction on the repository actor. `HealthRepository` owns the SwiftData containers, contexts and snapshot switch. The two list view models use `HealthSummaryReading` to fetch summaries independently of the export format. Imported data never enters Normal Chat, Benchmark, manual Session Context, `SessionFactsProvider`, UserDefaults or app logs. There is no HealthKit permission, CloudKit sync, Python runtime, routing or coaching integration.
- Security-scoped file access lasts through the read. The importer prefers a unique valid `export.xml` and otherwise detects a localized HealthData XML by its root. It skips unrelated files such as CDA, routes, ECGs and macOS metadata. It checks archive entry counts, paths, symlinks, encryption, the selected entry's actual byte count and CRC-32. Only the selected XML is staged. Unrelated payloads are never unpacked for validation.
- Input and expanded XML are each limited to 8 GiB. ZIP limits are 50,000 entries, 32 path components, 4,096 path bytes and 64 candidate XMLs. XML must be UTF-8 with its root in the first 256 KiB. Inline Apple structure declarations are accepted. Custom entities and external declarations are rejected and external resolution is disabled. Limits include nesting depth 64, 256 attributes per element, 4,096 source groups, 100,000 workout drafts, years 1900–2200 and 36,525 covered days.
- Leave room for the expanded XML, a temporary numeric SQLite database and both snapshots. The importer checks capacity with a 128 MiB reserve. File copying and decompression use 256 KiB blocks. A short streaming scan finds ExportDate, followed by a full streaming XML parse. SQLite batches observations in groups of 10,000 with an 8 MiB page cache. Only bounded workout and day summaries, source keys and parsing caches stay in memory. Selecting a shorter period can reduce scratch space but still requires reading the whole XML.
- Each import uses a new protected, backup-excluded directory in Application Support/HealthSnapshots. The temporary XML and samples are removed before the SwiftData snapshot is saved in batches. The app checks the report and row counts, then atomically publishes the selected directory ID. Relaunch cleans up unfinished and obsolete directories. Only normalized daily and workout summaries and import metadata persist. No bookmarks, profile, GPS, device identifiers, source names, notes or raw series are retained. Storage errors leave chat available.

### Compare with the Python prototype

Use the **same export**, **6 months** and **Europe/Zagreb**. The reference script has a fixed six-month window. Run only its local build command, without an end override, using a private output directory outside this repository. For example, with the synthetic fixture and a checkout containing the reference script, run the following.

```sh
python3 ../PrivateRunningCoach/health_coach_v2.py build PrivateRunningCoachTests/Fixtures/SyntheticHealth.zip \
  --tz Europe/Zagreb --root "$TMPDIR/coach-synthetic-comparison"
```

Compare the latest `athlete_profile.json` fields `timezone`, `summary.start`, `summary.end`, `summary.days`, `summary.by_sport`, `summary.running`, `summary.days_measured` and `coverage` with the overview and Import Quality. HR coverage is runs minus `running_missing_hr`. Compare individual days and workouts by local date, sport and start time in `daily_metrics.json` and `workouts.json`. Check overlap flags, sample sources and missing values before comparing rounded numbers. Swift retains full precision until display and requires a named source for fallback. Keep real exports, generated JSON, screenshots and personal totals private.

### iPhone checklist for Health Data

1. Save a ZIP under **On My iPhone**. With Airplane Mode on and Wi-Fi off, open Health Data before loading Qwen and import six months. Check dates, counts, coverage, a run, a day and Import Quality. Try light and dark appearance and a larger text size.
2. Force quit and reopen offline. Verify that the snapshot still opens. Cancel the picker and a replacement in progress. Try backgrounding during replacement. The previous results should remain.
3. Repeat the same import and check that counts stay stable. Replace it with a different period and verify the new dates. Try All history with enough free space and monitor responsiveness.
4. Load Qwen and send a message. Import again after accepting the unload notice. Reload and verify the conversation and manual context still work. Check Benchmark isolation.
5. Cancel deletion once, then confirm **Delete Health Data**. Reopen offline and verify the empty state, original file, model and settings. Send another chat message.

## Simulator and tests

Run the following from the repository root. Set `UDID` to an available simulator. For Health Data alone, omit the model variables and seeding step. To include real inference, set `MODEL_PATH` to your existing local file and `BUNDLE_ID` to the identifier used by your build.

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

The test target includes a matching synthetic XML and nested ZIP with an Apple-style inline DOCTYPE, plus a localized multi-block ZIP with a workout across midnight. Tests exercise the production importer and isolated SwiftData stores. A separate generated All history smoke test imported 100,000 distinct samples (10,988,957 XML bytes) in 0.79 s on an iPhone 17 Pro simulator running iOS 26.4 in Debug. The timer covered file staging through snapshot publication and excluded fixture generation. This single-day synthetic test measured neither peak memory nor physical-device performance. Large personal exports need separate device validation.

The chat screens forward actions to `ChatViewModel`. The `ModelStore` actor owns file operations. `ChatPromptBuilder` owns the text template and pruning. `LlamaEngine` serializes native work behind `InferenceEngine`. Use `xcrun swift-format lint --strict -r PrivateRunningCoach PrivateRunningCoachTests` to check formatting.

## Chat behavior

- Normal Chat rebuilds the prompt using completed turns and the current system prompt. Session facts are quoted once as user data. The window includes template tokens, the full output allowance and one end token. Oldest complete pairs drop first. Stopped, failed and capped replies stay visible but are excluded from subsequent prompts.
- Benchmark sends a single user message per request. It follows the GGUF's [Qwen text template](https://huggingface.co/Qwen/Qwen3.5-4B/blob/main/chat_template.jinja), including outer whitespace trimming and the closed `<think>\n\n</think>\n\n` assistant prefix. The model and tokenizer stay resident. Every turn discards its native context, including recurrent state.
- Start at 2,048 context tokens, 512 new tokens and temperature 0 (greedy). Positive temperatures use top-k, top-p and seed 42. The app prefers Metal on iPhone, CPU on Simulator, up to four CPU threads and 32-token batches.
- New Chat clears both transcripts, drafts and session context. The custom system prompt remains in memory. For chat, relaunch retains only local models, the selected filename and numeric preferences. Health snapshots persist independently. Backgrounding or memory pressure stops active work and releases the model. Load again to continue.
- Diagnostics reports timings, context size, omitted turns, token counts and the finish reason. Loading includes verification. An unavailable measurement appears as a dash.

## Manual chat checks

1. Send “My project code is ORBIT-73.” Then ask “What is my project code?” After New Chat, ask again and verify the prior value is unavailable.
2. Set session context to “The sample runner recorded five runs in April.” Ask “How many runs were recorded in April?” Then clear the conversation and session context and repeat.
3. Paste a complete benchmark prompt in Benchmark mode. Confirm that no extra conversation text is added.
4. Stop a long response, send another message, change context size, unload, reload and relaunch. Verify that the model file and safe preferences persist while chat content clears.
5. On iPhone, import the fully local file from Files, turn on Airplane Mode with Wi-Fi off, disconnect the Mac, relaunch and generate responses offline.

## Troubleshooting

If Xcode cannot find `llama`, run the setup script before opening the project. If a copy fails, check space, the exact file and its hash. If loading fails or iOS terminates the app, close other memory-intensive apps, choose 1,024 context tokens and lower the output cap. The 4,096 window is experimental. A simulator cannot establish an iPhone's available memory or Metal performance. For a budget error, reduce input or maximum new tokens and use **Edit & Retry**.
