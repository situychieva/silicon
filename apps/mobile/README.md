# PackCheck mobile (Flutter, iPhone)

PackCheck runs on one phone. Receipt scans and menu import use on-device text recognition. During packing, the phone compares visible packaging with the merchant's catalog photos. The phone keeps the catalog, packaging photos and order history locally. No API key or network connection is needed.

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
4. Move the receipt aside. Show one package at a time until you feel a vibration and see the count change. Two clear photo matches or two exact reads of the name and variant count one unit automatically. A partial label prompts you to show the full text. The phone counts what it sees, so keep other packages out of view. It cannot tell whether an item entered the bag.
5. For another unit of the same product, keep the first one out of view for at least 2.5 seconds before showing the next. **+N more** opens the full checklist. Counts update automatically, including hidden rows.
6. The last item verifies the order automatically when no checks remain. **Review** is optional for missing items or camera failures. Verified orders appear in **Order history**. **Cancel** drops the order without saving it and frees its number. Remove the receipt before scanning again.

Run `flutter test integration_test -d <simulator>` to exercise native OCR, catalog editing, automatic counting, corrections and history. Rehearse camera capture with real packaging on a physical phone.

### Packaging photos

Show one label or lid in good light against a plain background. The phone looks for a cluster of printed detail and color, discounts colors around the edges, and shows the crop it will use. A busy bag or hand can still get into the crop. If the preview misses the distinguishing mark, remove that view and try a closer shot. The app asks for a new photo when the crop is too small or lacks enough detail for a visual match.

Tap a product's camera or thumbnail to manage up to three angles. The first photo appears on the checklist. Packing compares the best angle of each product against the other products. The original picker files and compact crops stay on the phone. Existing single-photo entries keep their previous framing. Tap **Auto-crop** on an older photo to preview a new crop without taking another picture.

### MobileCLIP-S0 research build

Use this build only for noncommercial research under [Apple's model license](https://huggingface.co/apple/MobileCLIP-S0/blob/main/LICENSE). From `apps/mobile` with Flutter 3.50.3, run either command separately.

```sh
tool/mobileclip.sh run --profile -d <phone>
tool/mobileclip.sh test integration_test/mobile_clip_test.dart -d <simulator>
```

The script downloads the pinned [ONNX image encoder](https://huggingface.co/Xenova/mobileclip_s0) (45.5 MB) and license to `.context/tmp/mobileclip`, verifies SHA-256 and stages them with attribution for the Flutter command. Let it finish before building again. Ordinary builds omit the weights. The phone works offline.

After **Save**, the phone generates nine [reference views](../../docs/benchmarks/packaging-2026-12-19.md#reference-views) per new packaging photo in the background. It takes a 60% center crop, four more crops at 40%, 50%, 75% and 90% of the shorter side, and four rotations (±15° and ±30°) with the same framing as the 60% crop. SQLite caches the nine normalized 512-value embeddings by photo content, model and preprocessing version. The generated images are temporary.

Open **Start packing** with at least one packaging photo. Color matching works while the phone finishes indexing and rebuilds missing or stale entries, including older five-view caches. The checklist shows **MobileCLIP** when ready. Center one package in the camera and hold it steady for about a second. Two recent matches count an ordered unit. OCR and photo matching share the same count for a package in view. If the encoder fails, color matching resumes.

At up to two frames per second, the encoder reads the central 60% square once per sampled frame and ranks the full catalog by each product's best cosine similarity across views. The experimental match cutoffs are 0.71 with a 0.06 lead over the next product. Uncertain frames contribute no match. The center crop cannot detect hands or bag entry.

### Replay the six-package regression

With FFmpeg on the path, run this from `apps/mobile` after `flutter pub get`.

```sh
dart run tool/replay_packages.dart /path/to/IMG_0824.MOV
```

The tool registers full frames using the same automatic crop as the app. It tests two sets of six products independently, with one photo per product. Add `--both` to register both angles together, or `--cropped` to start with the original hand-cropped inputs.

Each run excludes all its reference frames and their immediate neighbors. The camera matcher sees the rest of the recording, including the receipt and idle periods. The tool checks every sampling offset at 10, 7.5, 6 and 5 fps for 18 runs per catalog. A pass requires one suggestion in each annotated window, in order, with no extras. The clip shows three bottles and three sauce cups from a 13-item receipt. This is a regression on one recording with same-clip references. It does not measure accuracy on new packaging, phone performance or bag entry. No video or reference images are shipped with the app.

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
    │   │   └── engine/ # pure Dart rules (README §6), receipt checks, frame sequencer, label matching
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
