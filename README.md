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

## Analytics Playground (Debug)

Open **Health Data → Analytics Playground** on an iPhone or simulator. Choose **Imported snapshot** or **Synthetic example**, select the analysis, period and metrics, then tap **Run Analysis**. The imported option is disabled until an import succeeds. The example runs entirely in memory. Switching sources leaves the active import intact.

The Swift service reads completed workout and daily summaries offline. It needs no GGUF. Results stay in memory and never enter chat or Benchmark. Release builds compile the service and exclude the playground and example.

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
- Compared with the Python prototype, Swift uses full-precision values until display, strictly earlier starts for peers, inclusive distance boundaries and known distance subtotals. It adds selectable metrics, calendar buckets, partial coverage and minimum sample counts for optional sleep outcomes. Rolling bins span the selected history. Activity can be filtered by sport. Daily statistics are a separate analysis. Natural-language routing and model integration are outside this milestone.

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
