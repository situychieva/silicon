# PackCheck mobile (Flutter, iPhone and Android)

PackCheck runs on one phone. Receipt scans and menu import use on-device text recognition. Use **Review** to confirm packed units. The [MobileCLIP research build](#mobileclip-s0-research-build) can also count products with packaging photos automatically. The phone keeps the catalog, packaging photos and order history locally. No API key or network connection is needed.

## Run

```sh
cd apps/mobile
flutter pub get
flutter run --profile -d <iphone>
```

### Live rehearsal

1. Open **Restaurant & menu** and tap **Add**. Take one photo, choose **Gallery**, or tap **Rotate 5s** and turn the package once. Check the selected photos and enter the receipt name including size and flavor. Tap **Add to inventory**, then **Save**. Finish an active order before editing the catalog.
2. To import a menu, choose screenshots or photograph pages. Tap **Read on device**. Use one product per row, for example `Coca-Cola 0.5 L 12 000 UZS`. Review each draft, remove headings and correct names, sizes or prices before saving. A failed page leaves the batch available for retry.
3. Open **Start packing** in landscape or portrait. Center the [printed item list](#on-device-receipts) in the guide. When **Receipt detected** appears, hold steady. The checklist appears over the full-screen camera as soon as the phone reads at least one item, even with an empty catalog. If it can't read any items, it retries once while the paper stays still. Reposition the receipt or tap **Capture** to try again. **Manual order** is available for catalog products.
4. Move the receipt aside. In **Manual review**, use **Review** to confirm each unit. In **MobileCLIP · Auto-count**, center one photographed package at a time. **Product detected** identifies a candidate. Frame the open bag close up with the front fold spanning most of the image. Keep your hand and the opening in view as you lower the item. **Packing…** means the transfer is pending. Withdraw your empty hand and leave the item visible inside. Look for **Packed** and a count change.
5. For identical items, leave a clear interval of at least 2.5 seconds before the next pickup. **+N more** opens the full checklist. Counts update automatically, including hidden rows.
6. **Check bag** means the view or the transfer needs attention. Put back wrong or extra items and tap **Put back or removed**. Use **Review** to confirm missed units. To reverse a count before verification, choose **Review → Remove a packed item → Remove one**. The last item verifies the order when no transfers or checks remain. Verified orders appear in **Order history**. **Cancel** drops the order and frees its number. Remove the receipt before scanning again.

Run `flutter test integration_test -d <simulator>` for the ordinary build and `tool/mobileclip.sh test integration_test -d <simulator>` for the research build. Rehearse on physical phones before relying on automatic counting.

### Offline bag entry prototype

The bundled [YOLOE-26n-Seg](https://docs.ultralytics.com/models/yoloe/) export runs in ONNX Runtime. The v2 model uses two prompts, an open paper bag and a hand with fingers. No runtime downloads or training are needed. To rebuild, run `uv run tool/export_bag.py` from this directory. Only the build step fetches weights. Change the asset filename in the script, detector and ignore rule if you replace the model, since the plugin caches assets by filename. See [model attribution](assets/models/YOLOE-NOTICE) and [Ultralytics licensing](https://www.ultralytics.com/license) before distribution.

1. **Recognize the product.** The research build requires two matching MobileCLIP crops in overlapping positions less than 700 ms apart. Product recognition starts the transfer check. The count stays unchanged while you hold the package.
2. **Check the bag and hand.** Only the recognition frame and the following frames of that deposit run YOLOE. It checks for a wide bag and supplies hand masks. The [front fold](lib/features/packing/data/front_rim.dart) comes from the image itself.
3. **Confirm one deposit.** The [tracker](lib/features/packing/domain/engine/rim_transfer.dart) follows the colors of the matched crop and the touching hand. It requires downward movement, progressive occlusion at the fold, hand withdrawal and a stable remnant for at least 180 ms. The [engine](lib/features/packing/domain/engine/packing_engine.dart) then counts once and stops tracking. A second hand, conflicting identity, loss of the fold or package, or a gap over 650 ms requires a check.

Use one item at a time. Similar colors, camera motion and dark or crumpled rims can defeat these checks. The app cannot detect unrecognized items or later removals. Check the contents before handoff. **Review** stays available after a model failure. A restart restores counts and flags interrupted transfers.

Run the deterministic scenarios or replay the six-package recording on a Mac with FFmpeg and an iOS simulator. The replay uses the MobileCLIP research build and its license terms.

```sh
flutter test test/features/packing/engine test/features/packing/bag_geometry_test.dart test/features/packing/rim_transfer_test.dart
tool/replay_bag.sh /path/to/IMG_0824.MOV <ios-simulator-id>
tool/replay_bag.sh /path/to/IMG_0824.MOV <ios-simulator-id> --second
tool/replay_bag.sh /path/to/IMG_0824.MOV <ios-simulator-id> --stream
```

**Historical result with the previous color and OCR matcher, 20 December 2026.** The iPhone 17 Pro simulator counted **all six deposits** in order with zero manual checks using both sets of catalog photos. Each run also tested six simulated withdrawals by reversing the observed approach just before release. None earned credit. The earlier continuous detector ran on all 260 packing frames. The simplified detector ran **124 times** with the first photo set and **115 times** with the second, a reduction of 52–56%. These counts measure model invocations. Battery savings and phone speed remain unmeasured.

| Product | First photo set | Second photo set |
|---|---:|---:|
| Coca-Cola | 6.7 s | 6.7 s |
| Fanta | 11.7 s | 11.7 s |
| Fuse Tea | 17.9 s | 17.9 s |
| Ketchup chili | 21.9 s | 22.0 s |
| Sarimsoqli | 25.7 s | 25.7 s |
| Pishloqli | 28.8 s | 28.8 s |

The replay creates a six-item checklist for the three bottles and three sauce cups shown in the clip. The printed receipt lists 13 items. The test checks the count and product order after each frame, the release timing for each unit and verification after the final release. It never supplies a manual correction. Both photo sets come from this recording. The default and `--second` runs exclude the corresponding reference frames and immediate neighbors from photo matching. The `--stream` run offers all frames at 100 ms intervals, skipping busy frames as the live camera does. All runs use the same camera analysis code.

This clip informed the detector and tracker thresholds. An earlier isolated tracker experiment missed deposits at 5 fps. Aim for 10 fps and use **Review** for uncertain counts. Validate on held-out neck-mounted clips on iOS and Android for false verifications, alert latency, sustained frame rate, heat and the nine-in-ten rehearsal target.

### Packaging photos

Center one package in good light against a plain background. Keep the size and flavor visible. For a flat lid, one clear photo may be enough. For a bottle or box, tap **Rotate 5s** when adding a product. Keep the phone steady and turn the product slowly through one full turn.

The phone samples one camera frame every half second for five seconds. It [automatically selects](lib/features/catalog/rotation.dart) three views, or fewer if fewer frames arrived. The first has the most sharp detail near the center. The next two favor different colors, layouts and moments in the turn. Only selected frames enter the draft. The first photo appears on the checklist.

Each selected photo goes through [YOLOE](lib/features/catalog/package_registration.dart) on the phone. A clear detection gets a padded crop. If the model fails, detects multiple packages or cannot produce a usable crop, **Using original photo** means the complete image stays in the draft. No other cropper runs. **Use original** also lets you reverse a crop. Tap a thumbnail and **Retake** to replace only that angle. Canceling keeps the previous shot. To edit saved photos, tap the product's camera or thumbnail. **Auto-crop** can process a saved original on request.

The catalog uses a separate box-only export of the same YOLOE-26n-Seg weights as the bag detector. Rebuild it with `uv run tool/export_bag.py --catalog`. Keep its asset name versioned because the runtime caches models by filename. See [model attribution](assets/models/YOLOE-NOTICE).

### MobileCLIP-S0 research build

Use this build only for noncommercial research under [Apple's model license](https://huggingface.co/apple/MobileCLIP-S0/blob/main/LICENSE). From `apps/mobile` with Flutter 3.50.3, run either command separately.

```sh
tool/mobileclip.sh run --profile -d <phone>
tool/mobileclip.sh test integration_test/mobile_clip_test.dart -d <simulator>
```

The script downloads the pinned [ONNX image encoder](https://huggingface.co/Xenova/mobileclip_s0) (45.5 MB) and license to `.context/tmp/mobileclip`, verifies SHA-256 and stages them with attribution for the Flutter command. Let it finish before building again. Ordinary builds omit the weights. The phone works offline.

After **Save**, the phone generates nine [reference views](../../docs/benchmarks/packaging-2026-12-19.md#reference-views) per new packaging photo in the background. It takes a 60% center crop, four more crops at 40%, 50%, 75% and 90% of the shorter side, and four rotations (±15° and ±30°) with the same framing as the 60% crop. SQLite caches the nine normalized 512-value embeddings by photo content, model and preprocessing version. The generated images are temporary.

Open **Start packing**. The checklist shows **Preparing MobileCLIP** while the phone fills cache gaps and warms the encoder. **Review** stays available throughout. If there are no usable photos for the remaining lines or the model fails, the checklist shows **Manual review**. Off-catalog products always require review. Only MobileCLIP identifies products in live video.

The research build keeps the reference encoder on the original two-thread ONNX CPU configuration. For live inference, the first session compares five warm runs of Core ML on iOS or NNAPI on Android with the CPU. The device uses acceleration only if the median is faster and the probe embeddings agree with CPU (cosine ≥ 0.9999). If acceleration is unavailable or fails, the phone uses CPU.

A dedicated isolate converts the central 60% square directly to 256 × 256 planar RGB. The matcher scans every view and keeps the top three distinct products by best cosine similarity. A score of at least 0.71 with a lead of at least 0.06 qualifies. Results already 700 ms old are discarded.

On a 30 fps stream, the phone searches about 15 times per second (64 ms minimum interval). After a qualifying match, it checks the next available frame immediately. Once two crops match less than 700 ms apart, the app shows the product name without a fade and starts the bag check. During the transfer the interval returns to 98 ms, about 10 fps. The phone drops frames while inference is busy.

### Profile package counting

For a short demo, save the six packaging photos in advance so the phone can cache the references. Wait for **MobileCLIP · Auto-count**. Show one package at a time. You can switch directly to a different product after a count. The 2.5-second absence rule applies to another unit of the same product.

For a quick speed check, use a test device or separate test app identifier. The profile harness uses a temporary catalog and generated camera frames. Run it with the same Flutter SDK as the app.

```sh
tool/mobileclip.sh drive --profile -d <phone> --driver=tool/benchmark_driver.dart \
  -t integration_test/mobile_clip_benchmark.dart
```

The default run checks five presentations with six products. It uses 720 × 1280 BGRA frames at 30 fps, one target and deliberately tied distractors. It checks for missed, incorrect and duplicate counts. The report includes preprocessing, inference, ranking and sample rate. It times the **Product detected** caption separately from the checklist update. The harness supplies a scripted sequence of bag observations after recognition to test the transfer logic without timing a physical deposit or YOLOE inference. With five presentations, p95 is the slowest observation.

Add `--dart-define=CLIP_FULL=true` for 20 presentations each with 6, 31 and 100 products. Override the number of presentations with `--dart-define=CLIP_TRIALS=10`. Setting `--dart-define=CLIP_SOAK_MINUTES=30` runs all sizes and keeps the 100-product order open for a 30-minute trial.

The recognition goals are a median under 150 ms and p95 under 250 ms. See the [iPhone 17 comparison](../../docs/benchmarks/mobileclip-recognition-2026-12-20.md). Generated frames exclude physical camera latency, autofocus and package positioning. Repeat the trial with real variants and unknown products before drawing conclusions about recognition accuracy.

Run `tool/mobileclip.sh test integration_test/mobile_clip_test.dart -d <simulator>` for the separate regression checks. Each catalog has distinct generated photos, including labels that differ only in the printed volume. The tests cover an unordered product, the wrong size, an unknown item, an interruption mid-match, a held item and two separate units.

### On-device receipts

Keep the item names and quantities inside the guide. The app crops landscape photos around the guide with a margin before scaling to at most 3072 pixels on the longest side. It runs [Apple Vision](https://developer.apple.com/documentation/vision/recognizing-text-in-images) on iOS or [bundled ML Kit text recognition](https://developers.google.com/ml-kit/vision/text-recognition/v2/android) on Android (Latin script). The model needs no setup, key or network. Dart matches the text against the local catalog.

The item list alone is enough. The phone assigns each scan a local order number such as `S1` and ignores printed order numbers. For a rehearsal, print these lines.

```text
1 x Cheeseburger
1 x French fries
1 x Chicken nuggets
1 x Apple pie
1 x Coca-Cola 500 ml
```

Use one item per line with a printed quantity (e.g. `2 x Apple pie` or `Apple pie x2`). A bare quantity column needs an `Item Qty` heading or a printed unit count such as `Items: 5` to distinguish quantities from prices. The scanner matches equivalent sizes like 500 ml and 0.5 L and keeps clear products missing from the catalog.

On iOS, the scanner also reads Russian delivery invoices. It pairs each name with the `шт` or `порц` quantity directly below it. The table heading, prices and `Количество блюд` total are optional.

The scanner skips blurry or clipped rows, unclear quantities and ambiguous matches. Packing starts immediately with the readable items. An amber **Check receipt** banner appears when the printed count differs or the scanner detects a skipped item. For example, **5 of 6 items read** means the checklist covers five units. The warning stays visible after reopening the order and does not block verification. Compare the checklist with the receipt even without a warning, since some gaps cannot be detected. If an item is missing, cancel and rescan or enter the order manually. If no items are readable, the app stays on the scan screen.

## First run on a physical iPhone

1. Open `ios/Runner.xcworkspace` in Xcode → **Runner** target → **Signing & Capabilities** → pick your **Team**. A free personal team works, but its builds expire after 7 days.
2. If `uz.packcheck.app` is already taken under your team, change the bundle ID there.
3. On the iPhone: Settings → Privacy & Security → **Developer Mode** on, then trust the developer certificate after the first install.
4. Run `flutter run --profile -d <iphone>`.

## Check

```sh
dart format lib test && flutter analyze && flutter test
```

CI (`.github/workflows/mobile.yml`) runs the same checks on every PR that touches `apps/mobile/**`.

## Layout

```text
lib/
├── main.dart
├── app/            # env config, router, theme, orientation lock
├── core/api/       # Dio client, ApiException
└── features/
    ├── home/       # merchant and packing entry points
    ├── catalog/    # menu import, inventory review and history
    ├── packing/
    │   ├── domain/ # PackingView: one class per packing screen
    │   │   └── engine/ # pure Dart rules (README §6), receipt checks and frame sequencer
    │   ├── application/ # session controller and haptics
    │   ├── data/   # capture, camera frame buffers and SQLite
    │   └── ui/     # scan, checklist, alert, final check and verified screens
    └── vision/     # local OCR channel and receipt parsing
```

Switch between merchant and packing mode with `context.go(...)`, not `push`. Each mode's page locks its orientation when it is built.

## Packing engine

The pure Dart engine applies [bag entry and removal rules](../../README.md#the-rules), reminders, corrections and automatic verification. Tests in `test/features/packing/engine/` feed timestamped hand masks, synthetic images and identities through the same engine.

## iOS

iOS needs 16.0 or later. The plugins use Swift Package Manager.
