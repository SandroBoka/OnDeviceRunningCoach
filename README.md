# PrivateRunningCoach

Browse Apple Health exports and chat with Qwen3.5 4B offline on iPhone. Health Data works without a model. Turn on **Use Health Data** in Normal Chat to ask English questions about an imported snapshot.

## Run the app

Use an Apple Silicon Mac with Xcode and an iOS Simulator runtime. Setup requires CMake 3.28+ or Python 3 with pip. Run these commands from the repository root.

```sh
Scripts/setup-llama.sh
open PrivateRunningCoach.xcodeproj
```

Initial setup downloads llama.cpp b13368 and ZIPFoundation 0.9.21. Select the **PrivateRunningCoach** scheme and a simulator in Xcode, then press **⌘R**.

**On iPhone (iOS 17+)**, keep the existing team, bundle ID and installation when upgrading. Select the connected iPhone and press **⌘R**. The update uses the existing model file and SwiftData store without a migration or reimport. For a first installation only, set a unique `APP_BUNDLE_ID` in `Local.xcconfig` and choose your team under **Signing & Capabilities**.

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

## Analytics Playground (Debug)

Open **Health Data → Analytics Playground** on an iPhone or simulator. Choose **Imported snapshot** or **Synthetic example**, select the analysis, period and metrics, then tap **Run Analysis**. The imported option is disabled until an import succeeds. The example runs entirely in memory. Switching sources leaves the active import intact.

The Swift service reads completed workout and daily summaries offline. It needs no GGUF. Playground previews stay in memory. Health chat runs its own scoped requests through the same service. Release builds exclude the playground, synthetic example and evaluation fixtures.

### Quick iPhone check

1. Run the **PrivateRunningCoach** scheme in Debug with the existing bundle ID and team. Keep the existing installation and import. Turn off Wi-Fi and cellular data. Open the heart button and **Analytics Playground**.
2. Choose **Synthetic example → Running Statistics → Whole snapshot → Run Analysis**. Check the March 7, 2026 anchor, seven runs, 35 km, 6:18/km and median HR of 156 bpm. The longest run is March 6. The latest and fastest is March 7 at 6:00/km.
3. Switch to **Compare Runs**, run again and expand **Reference runs**. March 2–6 total 25 km at 6:19/km and 156 bpm. March 7 is 19 s/km faster and 4 bpm higher. Power is unavailable. Expand **Facts JSON** and compare the values and units.
4. Choose **Imported snapshot**, run **Last Run** over the whole snapshot and compare it with **Health Data → Workouts → Running**. Check **Running Statistics** against the overview. Select only pace and verify the facts omit sleep and heart rate. Try a custom range and check that changing it clears the preview.

<details>
<summary>How the nine analyses work</summary>

The history anchor is the last covered day, one local day before export. Dates use the snapshot’s Gregorian calendar and time zone. Custom endpoints are inclusive and must be inside the snapshot. Presets show requested and covered dates separately. Current weeks and months run through the anchor. Calendar weeks begin Monday. Rolling periods count backwards from the exclusive end, with month-end clamping. A workout belongs to its local start day.

| Analysis | Calculation |
| --- | --- |
| Last Run | Latest start in range, with import order breaking ties. Incomplete runs remain visible. Pace uses active seconds per km. |
| Compare Runs | Up to five strictly earlier non-overlapping runs within ±15% of the latest distance, pooling indoor, outdoor and unknown environments. Target minus reference uses rounded seconds/km for pace and medians of observed per-run means for HR and power. |
| Running Statistics | Recorded count, non-overlapping distance, weighted pace, longest distance and fastest individual pace. Weighted pace divides total active seconds by total km over the same timed runs. The mean HR option adds the arithmetic mean of per-run means alongside their median. |
| Running Trend | Rolling or calendar weeks and months retain empty and partial buckets. Compare the first and final equal windows of up to 28 days, each at most half the covered days rounded down. Negative pace change means faster. The example compares March 1–3 with March 5–7. |
| Sleep and Running | Uses preceding sleep on timed, non-overlapping runs. Each run centres a ±15% distance group across all running environments. Keep the earliest match per date and the group with most dates, breaking ties by earliest centre. Split at median sleep, with equality in the upper group. Each comparison requires three measured dates per side. These are descriptive observations only. |
| Daily Metrics | Latest observation, coverage, median, mean and range per metric. Observed subtotals apply to steps, energy, walking/running distance and workout counts. Measurements on different days are unpaired. |
| Activity Summary | Counts, latest workout, active time and per-sport distances with coverage. All sports are included unless a sport is selected. |
| 5K Analysis | Timed, non-overlapping whole runs from 4.90 through 5.10 km. Shows the fastest and up to four most recent. No split or race time is inferred. The example qualifies on March 1, 5 and 7. |
| Training History for Planning | Selected running history, latest run, trailing 7- and 28-day summaries, other sports over 28 days and observed daily sleep over 7 days, all clipped to the selected history. A 14-day future length leaves 45 days of selected history unchanged. No plan is generated. |

**Sleep example.** Seven comparable dates split at 6.50 h. The three shorter-sleep dates have medians of 6.00 h, 6:30/km and 151 bpm. The four remaining dates have medians of 7.25 h, 6:09/km and 158.5 bpm. The pace difference is 21 s/km. The example contains preceding sleep only. Daily sleep, maximum HR and power remain unavailable.

</details>

<details>
<summary>Missing measurements, JSON and Python differences</summary>

- Missing records do not imply inactivity. A measured zero and a count of zero records remain numeric. Same-sport overlaps are excluded from performance summaries. Missing or overlapping distances yield an observed subtotal when possible. Incomplete totals are excluded from trend differences.
- The service can only use persisted summaries. It cannot reconstruct missing durations, measurements, routes or splits. Preceding sleep is capped at workout start. Daily sleep uses the importer’s noon-to-noon window. Daily mean HR, resting HR, HRV SDNN and run mean HR are separate metrics.
- **Facts JSON** uses schema version 1, stable keys, inclusive local ISO dates and numeric values with units. An unavailable measurement omits `value` and gives an `unavailable` reason. Unrequested fields are omitted. For lists longer than eight rows, the preview retains the first row and the final seven. `totalEvidence` and `omittedEvidence` describe the limit. Expand the on-screen evidence for more detail. Analysis time and UTF-8 bytes are outside the payload.
- Compared with the Python prototype, Swift uses full-precision values until display, strictly earlier starts for peers, inclusive distance boundaries and known distance subtotals. It adds selectable metrics, calendar buckets, partial coverage and minimum sample counts for optional sleep outcomes. Rolling bins span the selected history. Activity can be filtered by sport. Daily statistics are a separate analysis.

</details>

## Offline chat

Tap **Load Model** if the model is already installed. For a first import, save your existing Unsloth `Qwen3.5-4B-Q4_K_M.gguf` under **On My iPhone**. Leave 3 GB free for the app’s copy. Tap **Import Model → Import from Files**, select the file, then tap **Load**.

**Use Health Data** starts off. Ordinary Normal Chat streams replies using conversation history, editable instructions and optional Session Context. It makes no automatic health queries. **Benchmark** sends a single isolated user message. A smaller window can reduce memory use, but leaves less room for classification and answers.

### Try health chat on iPhone in Airplane Mode

1. Enable Airplane Mode and turn off Wi-Fi. Open the heart button and check the existing snapshot dates. If no snapshot exists, use **Import Health Data**. Importing unloads Qwen.
2. Load the local model, choose **Normal Chat** and turn on **Use Health Data**. Start with a 2,048-token window. The switch stays visible while you ask questions.
3. Ask “How did my last run compare with similar runs?” Expand **Data used** to check dates, sample sizes, values, units and limitations. The latest run determines the distance range. Indoor, outdoor and unlabelled runs are equally eligible for both comparisons and sleep analysis. Original labels remain in workout details. The new comparison can differ from earlier versions even on an unchanged import.
4. Ask “Analyze my last run.” Then ask “How did it compare?” Try “Only show the pace of my last run, no heart rate.” Inspect **Data used**. Try **Stop** while routing, analyzing or answering.
5. Turn the switch off. The ordinary conversation and draft return. Turn it back on and ask “How did it compare?” Expect a clarification. **New Chat** clears all conversations, drafts and manual context and turns the switch off.

### Privacy, scope and limits

- Health turns, selected facts and follow-up state stay in memory. Turning health use off, moving into Benchmark, deleting the snapshot or successfully replacing it clears the health conversation and cancels pending personal work. Failed imports retain the previous snapshot. Each analysis uses a single snapshot revision. The app checks it again before showing results. Backgrounding interrupts inference and releases the model.
- The English router checks the whole question for privacy, medical, location, live sensor and other unsupported requests. It uses full-question rules or one greedy, grammar-constrained Qwen call with a 192-token ceiling. That call sees only the question and at most one relevant previous user question from a successful single-scope turn. A general question uses no health records. Unconfirmed scopes and unsupported operations stop before any lookup.
- Swift validates both requests before fetching records and computes the answers. Ask about at most two scopes at once. Calendar and rolling periods are anchored to the last covered day. Weeks begin Monday. Today and yesterday use the current date in the snapshot time zone. Use YYYY-MM-DD for a literal day. Check the requested and covered dates for partial results.
- The same loaded model uses fresh inference state for each call. The answer gets fixed instructions, the current question and selected summaries. Editable prompts, manual context, prior replies, raw exports, location, record IDs and unrelated workouts stay out. There is no remote inference, chat log, automatic export or copy action for health replies. The app measures the complete prompt with Qwen’s tokenizer and reserves the selected output budget. It drops optional detail before falling back to the Swift summary.
- Personal drafts are buffered. Checks cover completion, formatting, selected quantities, ISO dates, common direction reversals and obvious causal claims. Swift supplies the comparison details and caveats. Missing data, unsupported calculations or failed checks produce an explanation or deterministic result. These checks cannot verify every paraphrase, implied claim, or association between a number and its subject. Inspect **Data used** when precision matters.
- Request peak or mean heart rate for a single run. Peak running power, daily trends, routes, splits and medical clearance are unavailable. Sleep relationships are observational. For 5K efforts, shortest active time and fastest pace can identify different whole runs. A request such as “Use my last 45 days of training to design a two-week running schedule” summarizes 45 historical days and keeps the 14-day future duration separate. Full plan generation is deferred.

### Run coach checks (Debug)

With Qwen loaded, open **Health Data → Development → Run coach checks**. Choose **Short synthetic conversation** for three end-to-end questions using the seven-run example, or **Routing only · 104 questions** for the full question bank. Only questions that need classification invoke Qwen in the routing run. Neither option reads the health store or an existing transcript. Keep the app in the foreground. **Stop** cancels the run.

When it finishes, tap **Save synthetic report**, choose **On My iPhone** in Files and save the JSON. It contains the synthetic questions, expected and actual routes, path, validation, fallback reason when needed, stage times and measured token counts. The short run also includes synthetic evidence and answers. Each new run replaces the previous in-memory report.

The XCTest Mac replay feeds recorded classifier outputs into the current router. On the supplied 104 examples it matched 104 routes, with 0 rejections, 0 wrong acceptances and 0 forbidden proposals. It used 21 recorded model responses. The historical hybrid matched 68. All 15 no-read fixtures also produced zero repository calls under a spy. Routing scores measure labels only. The bank includes questions with unsupported operators. The same examples informed rule development, so use fresh questions and the live device checks for an independent assessment.

## Tests

Press **⌘U** in Xcode. Model tests skip automatically when the GGUF is absent.

<details>
<summary>Command-line verification</summary>

After setup, select an available simulator ID from the destinations. Replace `SIMULATOR-UDID` in the following commands. The generic iOS checks disable signing only for the command.

```sh
xcodebuild -project PrivateRunningCoach.xcodeproj -scheme PrivateRunningCoach -showdestinations
project=(-project PrivateRunningCoach.xcodeproj -scheme PrivateRunningCoach -derivedDataPath .build/DerivedData -disableAutomaticPackageResolution)
simulator='platform=iOS Simulator,id=SIMULATOR-UDID'
xcodebuild "${project[@]}" -configuration Debug -destination "$simulator" test
xcodebuild "${project[@]}" -configuration Debug -destination "$simulator" CODE_SIGNING_ALLOWED=NO build
xcodebuild "${project[@]}" -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild "${project[@]}" -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

For just the fast replay add `-only-testing:PrivateRunningCoachTests/CoachRoutingTests/testMacReplay` to the test command. The simulator tests with a seeded model also exercise a grammar request followed by ordinary chat and a synthetic health answer at a 2,048-token context. The Release app should contain `router-prefix.txt`, `routes.gbnf` and `rule_patterns.json`. Check that `cases.json`, `mac-replay.json`, synthetic imports and model weights are absent.

</details>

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

- Disconnect the Mac, enable Airplane Mode and turn off Wi-Fi. Relaunch and verify the existing summaries. Use an isolated test installation for replacement or deletion checks.
- Send “My project code is ORBIT-73.” Ask “What is my project code?” Repeat after **New Chat** to check that the code was cleared.
- Set session context to “The sample runner recorded five runs in April.” Ask “How many runs were recorded in April?” Clear the chat and context, then repeat. Verify **Benchmark** ignores both.
- Stop a reply, send another message, change context size, unload, reload and relaunch. Check that the model file and preferences persist and the transcript clears.

For the Python prototype, use the same export, **6 months** and **Europe/Zagreb**. Compare **Running coverage** and **Import Quality** with `coverage` and `summary.days_measured` in `athlete_profile.json`.

</details>
