# Performance baseline harness

Issue #2 adds a test-only harness for current history load, search, and add paths. The opt-in XCUI harness below also measures real popup, search, and copy interactions. Neither harness runs in Release builds.

## What is measured

`MaccyTests/PerformanceBaselineTests.swift` generates synthetic history at these default sizes:

- 200 items
- 1,000 items
- 10,000 items
- 100,000 items

For each configured size, the harness records CSV rows for:

- `History.load.legacy`
- `History.load.archivePopup`
- `Popup.firstPaintProxy.legacy`
- `Popup.firstPaintProxy.archivePopup`
- `Search.exact`
- `Search.fuzzy`
- `Search.regexp`
- `Search.mixed`
- `ArchiveSearch.exact`, `ArchiveSearch.prefix`, `ArchiveSearch.fuzzy`, `ArchiveSearch.regexp`
- `SearchCache.build.Latest200`, `SearchCache.build.All`
- `SearchCache.prefix.Latest200`, `SearchCache.prefix.All`
- `History.add.unique`
- `History.add.duplicate`

Each row includes elapsed milliseconds, resident-memory delta, output count, duplicate rate, long-text controls, and binary-payload controls.

`Popup.firstPaintProxy.*` is a test-only SwiftUI layout/display proxy for the popup list using an `NSHostingView` at the default 450×800 window size. It does not open the production floating panel or change app behavior.

`*.archivePopup` rows import synthetic history into a temporary archive DB, then measure popup open through pinned + first recent page DTOs. They should return at most `popupRecentPageSize` rows (default 200), so 10k/100k runs show bounded popup load versus full legacy history load.

`SearchCache.build.*` times one cold build per scope. `SearchCache.prefix.*` times eight warm queries per scope with up to 24 results; the measurement includes reading result metadata, not payloads. RSS deltas reflect the whole test process, including allocator reuse. These rows exclude search scheduling, selection, and drawing.

## Settings layout probe

Set `TEST_RUNNER_RAVENCLIP_SETTINGS_PROBE=1` and run `ThemeWindowTests/testSettingsLayoutProbe` on an isolated macOS test host. It measures the first offscreen `NSHostingView` layout and the median of nine fresh-host layouts in the same process, in milliseconds.

| Pane | First, before → after | Warm median, before → after |
| --- | ---: | ---: |
| General | 178.1 → 104.5 | 65.6 → 69.1 |
| Appearance | 293.3 → 104.0 | 202.7 → 115.4 |
| Storage | 216.8 → 116.2 | 148.7 → 95.0 |

Measured in an isolated Debug build on macOS 27.2.1 / Xcode 27.2. The new viewport lays out one subtree instead of probing separate normal and scroll layouts. The Storage pane also no longer writes capture preferences while opening. The probe does not time the live window transition or interactions.

## Synthetic data controls

Full harness defaults:

```json
{
  "enabled": true,
  "sizes": [200, 1000, 10000, 100000],
  "duplicateRate": 0.1,
  "longTextEvery": 10,
  "longTextBytes": 4096,
  "binaryPayloadEvery": 20,
  "binaryPayloadBytes": 1024
}
```

- `duplicateRate`: fraction of generated items that reuse earlier content.
- `longTextEvery`: every Nth item gets long text.
- `longTextBytes`: approximate long-text payload size.
- `binaryPayloadEvery`: every Nth item gets PNG-typed binary payload data.
- `binaryPayloadBytes`: binary payload size.

## Commands

Smoke baseline, always bounded at 200 items:

```bash
xcodebuild test \
  -project Maccy.xcodeproj \
  -scheme Maccy \
  -destination 'platform=macOS' \
  -only-testing:MaccyTests/PerformanceBaselineTests/testPerformanceBaselineSmoke \
  CODE_SIGNING_ALLOWED=NO
```

Full/custom baseline uses `/tmp/maccy-performance-baseline.json`:

```bash
printf '%s' '{"enabled":true,"sizes":[200,1000,10000,100000],"duplicateRate":0.1,"longTextEvery":10,"longTextBytes":4096,"binaryPayloadEvery":20,"binaryPayloadBytes":1024}' > /tmp/maccy-performance-baseline.json
xcodebuild test \
  -project Maccy.xcodeproj \
  -scheme Maccy \
  -destination 'platform=macOS' \
  -only-testing:MaccyTests/PerformanceBaselineTests/testPerformanceBaselineFull \
  CODE_SIGNING_ALLOWED=NO
rm -f /tmp/maccy-performance-baseline.json
```

## Opt-in end-to-end UI baseline

Run in an unlocked, interactive macOS session with a US/QWERTY input source and Accessibility/event-posting permission for the Xcode UI test runner. Reserve test-only Command+Shift+F18 for this run; do not interact with the computer or run other UI tests concurrently. Use the Debug build and leave the archive feature enabled. The preflight handshake fails before sending a hotkey if XCUI did not launch the instrumented build. Use a valid local Xcode development signing configuration for both the app and UI runner; the runner and Debug app need access to the same temporary fixture directory. If macOS rejects the runner, cancel the alert and fix test signing, not Gatekeeper. If an installed copy has the same bundle ID, use a distinct test bundle ID rather than terminating the installed app.

```bash
result="${TMPDIR:-/tmp}/maccy-ui-performance-$(uuidgen).xcresult"
config=/tmp/maccy-performance-ui.json
# Use repetitions:1 for wiring checks; 1...20 are supported.
( set -o noclobber; printf '%s\n' '{"enabled":true,"repetitions":10}' > "$config" ) || exit 1
trap 'rm -f "$config"' EXIT
xcodebuild test \
  -project Maccy.xcodeproj \
  -scheme Maccy \
  -configuration Debug \
  -destination 'platform=macOS' \
  -parallel-testing-enabled NO \
  -only-testing:MaccyUITests/UIPerformanceBaselineTests/testEndToEndPerformanceBaseline \
  -resultBundlePath "$result" \
  CODE_SIGN_ENTITLEMENTS= ENABLE_APP_SANDBOX=NO
xcrun xcresulttool export attachments --path "$result" --output-path "${result%.xcresult}-attachments"
```

Without the config file, the test skips. Each repetition uses a fresh temporary archive database and payload directory, plus a run-private named pasteboard, not the general clipboard. Fixtures enter via the app's normal pasteboard watcher. The test seeds two text entries and one decodable, uncompressed 1536×1024 RGB TIFF (>4 MiB), then restarts the app with that database. Each repetition also writes distinct ~2 MiB plain text and >4 MiB TIFF payloads in the measured copy steps. This is a small real-UI workload, not a 10k/100k history benchmark.

| CSV operation | Start → observed endpoint | Cold / warm |
| --- | --- | --- |
| `hotkeyToSelectable` | Post global test chord through the OS → expected history row is XCUI-hittable in the real panel | First open after app relaunch / later open in same process |
| `firstKeyAfterIdleToSelectable` | After ≥1 s idle with an empty search field, post one `q` keyboard event to the test app → field contains `q`, unrelated anchor is absent, correct result is hittable | First search in relaunched process / repeat search in same process, both after idle |
| `largeTextCopyToSelectable`, `largeTIFFCopyToSelectable` | Start external write to private pasteboard with popup already open → newly captured text/image row is identified and hittable | First external capture in process / subsequent same-type capture in same process; TIFF pair starts after its own relaunch |

Every measured endpoint is followed by a real click and verification that the app writes the exact selected payload back to the private board and dismisses the popup. This proof is outside the latency and probe windows; rows appearing without working selection do not pass. Copy latency includes pasteboard write, normal poll interval, capture, and accessibility-visible update; it does not measure continuous responsiveness during ingest. Timings use a monotonic runner clock and include XCUI query/polling overhead, not compositor first paint or app launch. Cold means process-cold for that operation, not OS-cache-cold. Exact results depend on display/session and test runner scheduling.

The `.xcresult` contains `maccy-ui-performance-samples.csv` (all samples) and `maccy-ui-performance-summary.csv` (nearest-rank p50/p95 per operation and temperature, plus highest sampled resident peak in each group). Inspect `n`: with 10 repetitions p95 is the maximum. Raw metrics:

- `archive_payload_bytes`: logical bytes of original inline representations materialized from SQLite and external original representation reads completed by the app. Repeated reads count again; identifiers, derived text/thumbnails, startup/fixture/selection outside the window, and OS disk/page-cache I/O are not counted.
- `capture_payload_bytes`: original representation bytes returned by pasteboard bulk reads used to build the captured item. Not all pasteboard work is represented (e.g. validation `string(forType:)`, system-side copying, metadata reads).
- `baseline_resident_bytes`, `sampled_peak_resident_bytes`, `resident_samples`: app-process `MACH_TASK_BASIC_INFO` resident size at start/end and on a background timer targeting 5 ms. Peak is an observed maximum, not a true high-water mark, physical footprint, malloc total, or combined tester/app/pasteboard-daemon memory. Brief spikes may be missed. Probe windows start before posting input and end after XCUI notices readiness; telemetry handshakes are outside the latency timer but their edges bracket the counters and memory samples.

Use these fixture-access overrides only for the isolated Debug test build, not for shipping builds. No XCUI baseline numbers are claimed here. On macOS 27.2.1 / Xcode 27.2, the isolated hosted suite passed (253 tests, 1 opt-in skip, 0 failures); the UI runner did not establish a session. The data below is from the earlier path/proxy harness and is not end-to-end evidence.

## Baseline run

Captured 2026-05-25 on macOS 26.5, arm64, Xcode 26.4.1 (17E202), while preparing issue #2 popup proxy baseline.

```csv
items,duplicate_rate,long_text_every,long_text_bytes,binary_every,binary_bytes,operation,duration_ms,memory_delta_bytes,output_count
200,0.1,10,4096,20,1024,History.load,3.675,589824,200
200,0.1,10,4096,20,1024,Popup.firstPaintProxy,41.873,7454720,200
200,0.1,10,4096,20,1024,Search.exact,0.990,16384,2
200,0.1,10,4096,20,1024,Search.fuzzy,20.431,49152,200
200,0.1,10,4096,20,1024,Search.regexp,0.941,98304,200
200,0.1,10,4096,20,1024,Search.mixed,1.615,0,200
200,0.1,10,4096,20,1024,History.add.unique,5.766,294912,201
200,0.1,10,4096,20,1024,History.add.duplicate,2.987,32768,201
1000,0.1,10,4096,20,1024,History.load,16.390,2719744,1000
1000,0.1,10,4096,20,1024,Popup.firstPaintProxy,43.528,7847936,1000
1000,0.1,10,4096,20,1024,Search.exact,4.991,16384,2
1000,0.1,10,4096,20,1024,Search.fuzzy,102.911,163840,1000
1000,0.1,10,4096,20,1024,Search.regexp,2.805,49152,1000
1000,0.1,10,4096,20,1024,Search.mixed,7.389,0,1000
1000,0.1,10,4096,20,1024,History.add.unique,15.721,131072,1001
1000,0.1,10,4096,20,1024,History.add.duplicate,7.729,49152,1001
10000,0.1,10,4096,20,1024,History.load,166.854,27934720,10000
10000,0.1,10,4096,20,1024,Popup.firstPaintProxy,101.310,30654464,10000
10000,0.1,10,4096,20,1024,Search.exact,47.277,0,2
10000,0.1,10,4096,20,1024,Search.fuzzy,1030.025,475136,3952
10000,0.1,10,4096,20,1024,Search.regexp,27.962,835584,10000
10000,0.1,10,4096,20,1024,Search.mixed,73.756,0,10000
10000,0.1,10,4096,20,1024,History.add.unique,141.810,147456,10001
10000,0.1,10,4096,20,1024,History.add.duplicate,68.391,32768,10001
100000,0.1,10,4096,20,1024,History.load,1658.632,123387904,100000
100000,0.1,10,4096,20,1024,Popup.firstPaintProxy,791.231,176029696,100000
100000,0.1,10,4096,20,1024,Search.exact,468.589,-17006592,2
100000,0.1,10,4096,20,1024,Search.fuzzy,10326.960,-222035968,7136
100000,0.1,10,4096,20,1024,Search.regexp,275.420,-11878400,100000
100000,0.1,10,4096,20,1024,Search.mixed,777.603,-186974208,100000
100000,0.1,10,4096,20,1024,History.add.unique,1616.221,4227072,100001
100000,0.1,10,4096,20,1024,History.add.duplicate,743.385,-393216,100001
```

Memory deltas are point-in-time resident-size deltas; negative rows can occur when runtime cleanup happens during measurement.

Note: historical CSV above predates issue #8 operation renames. New runs emit `.legacy` and `.archivePopup` rows for direct comparison.

## Issue #8 archive popup comparison run

Captured 2026-05-26 on same local macOS/Xcode test host while implementing issue #8.

```csv
items,duplicate_rate,long_text_every,long_text_bytes,binary_every,binary_bytes,operation,duration_ms,memory_delta_bytes,output_count
10000,0.1,10,4096,20,1024,History.load.legacy,272.058,47562752,10000
10000,0.1,10,4096,20,1024,History.load.archivePopup,32.778,4882432,200
10000,0.1,10,4096,20,1024,Popup.firstPaintProxy.legacy,139.155,32292864,10000
10000,0.1,10,4096,20,1024,Popup.firstPaintProxy.archivePopup,50.353,5914624,200
100000,0.1,10,4096,20,1024,History.load.legacy,2653.716,300580864,100000
100000,0.1,10,4096,20,1024,History.load.archivePopup,57.010,4472832,200
100000,0.1,10,4096,20,1024,Popup.firstPaintProxy.legacy,846.470,447234048,100000
100000,0.1,10,4096,20,1024,Popup.firstPaintProxy.archivePopup,36.260,5652480,200
```
