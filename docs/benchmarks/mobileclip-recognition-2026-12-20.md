# Live package recognition on iPhone 17

**All three catalogs met the recognition goals of under 150 ms median and 250 ms p95.** With 100 products, the median fell by 52.6 ms (27.1%) and p95 by 51.5 ms (23.3%). All 120 scripted presentations across both builds counted exactly once, with zero missed, incorrect or duplicate counts.

## Presentation to product caption

Times and absolute savings are in milliseconds. Each row compares 20 presentations per build. The caption identifies the product before it goes into the bag.

| Products | p50 before → after | p50 saved | p95 before → after | p95 saved |
|---:|---:|---:|---:|---:|
| 6 | 189.2 → 119.8 | 69.4 (36.7%) | 229.4 → 176.6 | 52.8 (23.0%) |
| 31 | 187.2 → 139.1 | 48.1 (25.7%) | 228.0 → 168.6 | 59.4 (26.1%) |
| 100 | 194.3 → 141.6 | 52.6 (27.1%) | 221.4 → 169.9 | 51.5 (23.3%) |

## Presentation to simulated count

These times in milliseconds include recognition and a scripted transfer. After the caption appears, the harness supplies [bag and hand observations](../../apps/mobile/test/support/bag_scene.dart) to the real transfer tracker. The tracker still requires a stable remnant for at least 180 ms after release. The simulation excludes physical handling and YOLOE inference.

| Products | p50 before → after | p50 saved | p95 before → after | p95 saved |
|---:|---:|---:|---:|---:|
| 6 | 884.7 → 814.8 | 69.9 (7.9%) | 923.5 → 867.9 | 55.6 (6.0%) |
| 31 | 884.0 → 836.9 | 47.1 (5.3%) | 947.8 → 873.1 | 74.7 (7.9%) |
| 100 | 892.4 → 851.6 | 40.9 (4.6%) | 955.4 → 925.8 | 29.6 (3.1%) |

## Processing per sample

Stage timings show **p50 / p95 in milliseconds**. The sample rate covers both search and bag tracking. It increased by 4.34 samples/s (43.4%) for 6 products, 4.26 (42.6%) for 31 and 3.93 (39.2%) for 100.

| Products | Build | Samples | Samples/s | Preprocessing | Inference | Ranking |
|---:|---|---:|---:|---:|---:|---:|
| 6 | Before | 826 | 10.00 | 2.268 / 4.120 | 26.259 / 28.234 | 0.135 / 0.155 |
| 6 | After | 1,167 | 14.34 | 2.365 / 4.362 | 28.560 / 34.224 | 0.158 / 0.191 |
| 31 | Before | 827 | 10.00 | 2.254 / 3.920 | 26.386 / 27.344 | 0.694 / 0.749 |
| 31 | After | 1,167 | 14.27 | 2.428 / 4.556 | 32.538 / 35.150 | 0.860 / 0.907 |
| 100 | Before | 829 | 10.01 | 2.243 / 4.036 | 26.433 / 27.586 | 2.166 / 2.507 |
| 100 | After | 1,146 | 13.93 | 2.428 / 4.860 | 32.751 / 35.980 | 2.648 / 3.034 |

The shorter wait between samples reduced recognition latency even though each stage took longer in the second run. Median inference increased by 2.3–6.3 ms. The two runs cannot isolate the cause of that increase. The [CSV](mobileclip-recognition-2026-12-20.csv) gives the signed change (after minus before) and percentage change for every metric.

## Method

On 20 December 2026 we ran the [Flutter profile benchmark](../../apps/mobile/integration_test/mobile_clip_benchmark.dart) twice on the same physical iPhone 17 (iOS 27.2.1, Flutter 3.50.3). Each build ran 20 presentations per catalog in the same order, from 6 to 100 products. We used the [full profile configuration](../../apps/mobile/README.md#profile-package-counting) with `--dart-define=CLIP_FULL=true`. We launched the tests under a separate app ID with Xcode device tools and collected Flutter's report from the app container.

- **Before** uses `4b94e57` with a 98 ms sampling interval and a 200 ms caption fade.
- **After** searches at 64 ms intervals and takes the next available frame after a qualifying match. The caption appears without a fade. Both builds skip frames while busy and use a 98 ms interval during bag tracking.
- Both builds require two fresh matches less than 700 ms apart, a cosine score of at least 0.71 and a lead of at least 0.06. Duplicate protection, bag-entry checks and the model are unchanged.

The test feeds the live screen generated 720 × 1280 BGRA frames at 30 fps. MobileCLIP-S0 ranks nine views per product. One product has a distinct target photo. The others share a distractor photo, forcing a tie between different product IDs. The time before each target varies to sample different points in the camera cycle. Model preparation and indexing finish before measurement starts.

Both timers start when the test switches to the target. The test polls the widget tree every 8 ms, first for the target caption and then for the updated quantity. It detects the caption as soon as Flutter inserts it, even during a fade. The measured improvement therefore excludes the old fade duration. We use nearest ranks, so p50 and p95 are the 10th and 19th observations in each sorted set of 20. Savings are calculated from unrounded values as `before − after` and divided by the baseline for percentages.

## Accuracy checks and limits

The benchmark checked that recognition alone left the count unchanged, each deposit added one target, the distractor stayed at zero and the quantity held between presentations. The [separate recognition regression suite](../../apps/mobile/integration_test/mobile_clip_test.dart) also passed in profile mode on the same phone with 6, 31 and 100 products. It covered an unordered item, a wrong size, an unknown package, an interruption during confirmation and two separate units.

These checks use generated images. They cannot establish accuracy on real packages or measure camera capture, autofocus and positioning delays. The short comparison excludes thermal, battery and sustained testing.
