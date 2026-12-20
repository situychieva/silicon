# MobileCLIP package counting on iPhone 17

> These measurements were taken before the bag-entry check was integrated. The measured build counted immediately after two matching frames. The current app requires a confirmed deposit and reports recognition and simulated count latency separately. The times below exclude the deposit.

**The optimized build met both latency goals on generated frames in all three catalog sizes.** With 100 products, median time to update the checklist fell from 876 to 179 ms and p95 from 1,082 to 221 ms. Removing color matching and live package OCR alone left sampling near two frames per second. The optimized build sampled about ten times per second.

On 20 December 2026 we ran the [profile harness](../../apps/mobile/README.md#profile-package-counting) on one iPhone 17 with iOS 27.2.1 and Flutter 3.50.3. The app received generated 720 × 1280 BGRA frames at 30 fps through the live screen. The device ran the actual MobileCLIP-S0 model and checklist. Camera capture, autofocus, human positioning, model preparation and initial indexing are outside the latency measurement.

To reproduce the original counting behavior, use the harness at commit `305e7fc` with `--dart-define=CLIP_FULL=true`. The default demo check runs five presentations with six products. On this phone the wireless Flutter driver could not attach, so we launched the profile entry point under a separate app identifier and collected its timing output from an app-local file using Xcode device tools.

## Results

Each time column shows **p50 / p95 in milliseconds**, using nearest ranks. Checklist time starts when the test switches to the target and ends when it observes the new count in the widget tree, polled every 8 ms. It includes scheduling and confirmation over two frames. The goals were under 300 ms at p50 and under 500 ms at p95. Each row covers 20 presentations, so p95 is the second slowest of 20. The other columns describe a single accepted sample. Preprocessing includes isolate transfer, inference includes the native round trip and normalization, and ranking covers all registered views.

| Build | Products | Samples/s | Preprocess | Inference | Rank | Checklist |
|---|---:|---:|---:|---:|---:|---:|
| Original | 6 | 1.94 | 29.41 / 32.26 | 46.75 / 49.31 | 0.16 / 0.17 | 806 / 1067 |
| Removal only | 6 | 1.94 | 27.45 / 30.59 | 44.27 / 45.98 | 0.18 / 0.20 | 891 / 1086 |
| Optimized | 6 | 10.01 | 2.23 / 3.93 | 26.21 / 27.14 | 0.14 / 0.15 | 179 / 228 |
| Original | 31 | 1.94 | 29.17 / 32.96 | 47.20 / 49.12 | 0.77 / 0.83 | 884 / 1103 |
| Removal only | 31 | 1.94 | 28.34 / 31.92 | 43.52 / 45.75 | 0.84 / 0.90 | 875 / 1088 |
| Optimized | 31 | 9.99 | 2.23 / 3.77 | 26.32 / 27.37 | 0.70 / 0.75 | 180 / 239 |
| Original | 100 | 1.94 | 29.80 / 33.05 | 46.77 / 48.93 | 2.44 / 2.61 | 876 / 1082 |
| Removal only | 100 | 1.94 | 29.32 / 32.01 | 42.90 / 45.09 | 2.54 / 2.79 | 907 / 1095 |
| Optimized | 100 | 9.98 | 3.36 / 5.87 | 34.98 / 36.60 | 2.62 / 2.71 | 179 / 221 |

The original build used commit `0ea807c` with timing instrumentation. Removal only disabled color matching and live label OCR while retaining 495 ms sampling, per-frame isolates and the original CPU encoder. The optimized build used the 98 ms interval, a persistent worker, direct tensor conversion and single-pass ranking. Five warm calls per provider gave median times of 25.6 ms for CPU and 33.0 ms for Core ML. The iPhone selected CPU.

## Additional 100-product samples

We stopped the longer trial early to focus on the demo and accuracy checks. The 4 completed groups cover 80 presentations in 320.8 seconds, including the first 20 used above. The phone processed 3,206 samples at 9.99 samples per second. The [per-group CSV](mobileclip-iphone-2026-12-20.csv) includes all completed measurements. Incomplete groups are excluded.

| Build | Products | Samples/s | Preprocess | Inference | Rank | Checklist |
|---|---:|---:|---:|---:|---:|---:|
| First 20 | 100 | 9.98 | 3.36 / 5.87 | 34.98 / 36.60 | 2.62 / 2.71 | 179 / 221 |
| Last full 20 | 100 | 9.98 | 3.45 / 6.11 | 35.19 / 36.67 | 2.64 / 2.73 | 209 / 259 |

Across the completed groups, median checklist latency was 178–209 ms and p95 was 221–259 ms. Median inference took 35.0–35.2 ms. These results do not establish sustained thermal performance.

## Accuracy checks

Each build saw 20 presentations per catalog for the speed comparison. One target had a distinct reference and all other product IDs deliberately shared the same distractor image. Each ID contributed nine views. The target stayed visible for another 450 ms after counting. Tied distractors filled the gap of at least 3.15 seconds before the next unit. The test checked the target quantity and that the ordered distractor stayed at zero. All 120 completed optimized presentations and all 60 in each comparison build counted exactly once. No distractor was counted.

The timing trial checks ranking cost, ambiguity, repeated units and scheduling. Its two distinct images cannot establish accuracy on 100 different packages.

The [separate regression test](../../apps/mobile/integration_test/mobile_clip_test.dart) ran in profile mode on the same iPhone and on the iOS simulator in debug mode. Each catalog used distinct generated photos, including tea labels that differed only in printed volume. Each scenario passed at all three sizes.

| Scenario | Observed behavior |
|---|---|
| A known product outside the order | The checklist showed “Not ordered” and counts stayed at zero. |
| A 505 ml tea package with only 500 ml ordered | No tea counted. |
| An unknown oats package | The matcher made no suggestion and left the checklist unchanged. |
| Interruption during the second match | The late result was ignored. Two new matches were required. |
| A held item and a later second unit | One count while held, then one more after removal. The saved order had two units. |

These are scripted regression checks. They do not estimate accuracy with physical packaging, glare, motion or live camera capture. No Android hardware measurements were taken.
