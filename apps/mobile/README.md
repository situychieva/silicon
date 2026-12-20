# PackCheck mobile (Flutter, iPhone and Android)

PackCheck runs on one phone. Receipt scans and menu import use on-device text recognition. Use **Review** to confirm packed units. The [MobileCLIP research build](#mobileclip-s0-research-build) can also count products with packaging photos automatically. The phone keeps the catalog, packaging photos and order history locally. No API key or network connection is needed.

## Run

```sh
cd apps/mobile
flutter pub get
flutter run --profile -d <iphone>
```

### Live rehearsal

1. Open **Restaurant & menu**. Inventory starts empty. Tap **Add**, enter the receipt name including size and flavor, then take or choose a packaging photo. Check the automatic crop and add another angle if needed. Tap **Apply**, then **Save**. Finish an active order before editing the catalog.
2. To import a menu, choose screenshots or photograph pages. Tap **Read on device**. Use one product per row, for example `Coca-Cola 0.5 L 12 000 UZS`. Review each draft, remove headings and correct names, sizes or prices before saving. A failed page leaves the batch available for retry.
3. Open **Start packing** in landscape or portrait. Center the [printed item list](#on-device-receipts) in the guide. When **Receipt detected** appears, hold steady. The checklist appears over the full-screen camera as soon as the phone reads at least one item, even with an empty catalog. If it can't read any items, it retries once while the paper stays still. Reposition the receipt or tap **Capture** to try again. **Manual order** is available for catalog products.
4. Move the receipt aside. In **Manual review**, tap **Review** and select the missing item to confirm one unit. Repeat for remaining units. Choose **Keep packing** to leave a count unchanged. **+N more** opens the full checklist.
5. In **MobileCLIP · Auto-count**, center one photographed package at a time until the count changes. Keep other packages out of view. Before showing another unit of the same product, keep the previous one out of view for at least 2.5 seconds. The camera cannot tell whether an item entered the bag.
6. The last item verifies the order automatically when no checks remain. Verified orders appear in **Order history**. **Cancel** drops the order without saving it and frees its number. Remove the receipt before scanning again.

Run `flutter test integration_test -d <simulator>` for the ordinary build and `tool/mobileclip.sh test integration_test -d <simulator>` for the research build. Rehearse camera capture with real packaging on a physical phone.

### Packaging photos

Show one label or lid in good light against a plain background. The phone looks for a cluster of printed detail and color, discounts colors around the edges, and shows the crop it will use. A busy bag or hand can still get into the crop. If the preview misses the distinguishing mark, remove that view and try a closer shot. The app asks for a new photo when the crop is too small or lacks enough detail for a visual match.

Tap a product's camera or thumbnail to manage up to three angles. The first photo appears on the checklist. MobileCLIP compares the best angle of each product against the other products. The original picker files and compact crops stay on the phone. Existing single-photo entries keep their previous framing. Tap **Auto-crop** on an older photo to preview a new crop without taking another picture.

### MobileCLIP-S0 research build

Use this build only for noncommercial research under [Apple's model license](https://huggingface.co/apple/MobileCLIP-S0/blob/main/LICENSE). From `apps/mobile` with Flutter 3.50.3, run either command separately.

```sh
tool/mobileclip.sh run --profile -d <phone>
tool/mobileclip.sh test integration_test/mobile_clip_test.dart -d <simulator>
```

The script downloads the pinned [ONNX image encoder](https://huggingface.co/Xenova/mobileclip_s0) (45.5 MB) and license to `.context/tmp/mobileclip`, verifies SHA-256 and stages them with attribution for the Flutter command. Let it finish before building again. Ordinary builds omit the weights. The phone works offline.

After **Save**, the phone generates nine [reference views](../../docs/benchmarks/packaging-2026-12-19.md#reference-views) per new packaging photo in the background. It takes a 60% center crop, four more crops at 40%, 50%, 75% and 90% of the shorter side, and four rotations (±15° and ±30°) with the same framing as the 60% crop. SQLite caches the nine normalized 512-value embeddings by photo content, model and preprocessing version. The generated images are temporary.

Open **Start packing**. The checklist shows **Preparing MobileCLIP** while the phone fills cache gaps and warms the encoder. **Review** stays available throughout. If there are no usable photos for the remaining lines or the model fails, the checklist shows **Manual review**. Off-catalog products always require review. Live video never goes through text recognition or a color matcher.

The research build keeps the reference encoder on the original two-thread ONNX CPU configuration. For live inference, the first session compares five warm runs of Core ML on iOS or NNAPI on Android with the CPU. The device uses acceleration only if the median is faster and the probe embeddings agree with CPU (cosine ≥ 0.9999). If acceleration is unavailable or fails, the phone uses CPU.

At up to ten samples per second, a dedicated isolate converts the central 60% square directly to 256 × 256 planar RGB. The camera drops incoming frames while a sample is processing. The matcher scans every view and keeps the top three distinct products by best cosine similarity. A score of at least 0.71 with a lead of at least 0.06 qualifies. Two qualifying matches less than 700 ms apart count an ordered unit. Results already 700 ms old are discarded.

### Profile package counting

For a short demo, save the six packaging photos in advance so the phone can cache the references. Wait for **MobileCLIP · Auto-count**. Show one package at a time. You can switch directly to a different product after a count. The 2.5-second absence rule applies to another unit of the same product.

For a quick speed check, use a test device or separate test app identifier. The profile harness uses a temporary catalog and generated camera frames. Run it with the same Flutter SDK as the app.

```sh
tool/mobileclip.sh drive --profile -d <phone> --driver=tool/benchmark_driver.dart \
  -t integration_test/mobile_clip_benchmark.dart
```

The default run checks five presentations with six products. It uses 720 × 1280 BGRA frames at 30 fps, one target and deliberately tied distractors. It checks for missed, incorrect and duplicate counts. The report includes preprocessing, inference, ranking, achieved sample rate and time from switching the input to observing the new checklist count. With five presentations, p95 is the slowest observation.

Add `--dart-define=CLIP_FULL=true` for 20 presentations each with 6, 31 and 100 products. Override the number of presentations with `--dart-define=CLIP_TRIALS=10`. Setting `--dart-define=CLIP_SOAK_MINUTES=30` runs all sizes and keeps the 100-product order open for a 30-minute trial.

The goals are a median under 300 ms and p95 under 500 ms. The [iPhone 17 results](../../docs/benchmarks/mobileclip-iphone-2026-12-20.md) compare the original and optimized builds. Generated frames exclude physical camera latency, autofocus and package positioning. Repeat the trial with real variants and unknown products before drawing conclusions about recognition accuracy.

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

The pure Dart engine counts a detected unit only on an unfinished line with no open checks. It handles reminders, corrections and automatic verification. Tests in `test/features/packing/engine/` also exercise scripted hand and bag observations. The live scanner cannot detect pickups, drops or removals.

## iOS

iOS needs 16.0 or later. The plugins use Swift Package Manager.
