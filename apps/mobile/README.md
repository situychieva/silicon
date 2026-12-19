# PackCheck mobile (Flutter, iPhone)

The app includes an offline preview, a private live packing mode and local restaurant inventory. The [v0 mobile plan](../../docs/mobile-plan.md) covers merchant setup, the local Dart engine, SQLite and [direct OpenAI vision calls](../../README.md#vision-client) on one private demo phone.

## Run

```sh
cd apps/mobile
flutter pub get

# Scripted preview (default). Works offline.
flutter run
```

| Define | Values | Default |
|---|---|---|
| `API_MODE` | `fake` \| `live` | `fake` |
| `API_BASE_URL` | absolute `http(s)://host:port` | `http://localhost:8000` |

A bad value fails at launch. The app never silently falls back to fake data. Run the private demo with `flutter run --profile --dart-define=API_MODE=live -d <iphone>`. Receipts are read on the phone. Packing frames, package labels and menu imports use OpenAI. SQLite stores order state.

### Live rehearsal

1. Open **Restaurant & menu**. Inventory starts empty. Tap **Add**, enter a product name and take or choose a clear packaging photo. Tap **Apply**, then **Save**. The restaurant name is optional. Every sampled frame includes the full catalog and available compact references.
2. For AI import, enter the temporary key first. Select menu screenshots or photograph pages, then read them together. Check flagged prices and variants. **Save** commits the reviewed inventory. Finish an active order before editing the catalog.
3. Open **Start packing** in landscape. Center a light [printed receipt](#on-device-receipts) in the guide. Automatic capture uses a local brightness, print and motion heuristic. Use **Capture now** if it misses. Remove and reposition a rejected receipt or choose **Manual order**.
4. During packing, preview samples are taken at about 4 fps. Every other sample is encoded off the UI thread at up to 960 px and sent for analysis. The header shows capture-to-ordered-result latency. The debug console reports speech latency and token counts. A five-second delay pauses recognition. Check the bag before retrying.
5. Use **Finish** for missing or uncertain items. Confirm one unit at a time. Without a key, scan or enter orders and use **Finish** to check them manually. Verified orders appear in **Order history**. Use a fresh receipt number for each rehearsal. Numbers remain reserved in this installation.
6. **Replay packing photos** uses a separate in-memory order. Enter an order, then select consecutive frames in order at two frames per second. This sends the selected images to OpenAI and leaves real orders untouched.

Run `flutter test integration_test/manual_order_test.dart -d <simulator>` for the keyless inventory and packing smoke test. The scripted tests do not establish recognition accuracy. Rehearse on physical hardware with labeled footage before relying on automatic checks.

### On-device receipts

In live mode, the full-resolution still goes to [Apple Vision](https://developer.apple.com/documentation/vision/recognizing-text-in-images) on iOS or [bundled ML Kit text recognition](https://developers.google.com/ml-kit/vision/text-recognition/v2/android) on Android (Latin script). The model needs no setup, key or network. Dart matches the text against the local catalog. A failed scan never uploads the still. With a key, **subsequent packing frames can show the paper** if it stays in view.

For a rehearsal, print a simple ticket like this with a fresh number. Keep the number, every item and the footer in frame.

```text
Order #1042
1 x Cheeseburger
1 x French fries
1 x Chicken nuggets
1 x Apple pie
1 x Coca-Cola 500 ml
Items: 5
```

Use one item per line with a printed quantity (e.g. `2 x Apple pie` or `Apple pie x2`). A bare quantity column needs an `Item Qty` heading or a printed unit count. End with the unit count, a total amount, `Thank you` or `End`. Prefer a unit count so the scanner can catch missing rows. It checks names and variants against the catalog, including equivalent sizes like 500 ml and 0.5 L. Clear new products stay on the order. Ambiguous variants, uncertain rows and unsupported formats need a rescan or manual order.

Run `flutter test integration_test/local_receipt_test.dart -d <device>` for a keyless native OCR smoke test on a generated two-column JPEG.

### Vision key (`API_MODE=live`)

`live` binds the direct OpenAI client. Enter the [temporary key](../../README.md#private-demo-key) at runtime: Home → **Vision key**. Stop mirroring and recording first.

- The field is masked and cleared on submit. The key is saved in the iOS Keychain (`flutter_secure_storage`, this device only, readable only while unlocked, no iCloud sync) and loaded before the first screen, so you enter it once.
- **Clear key** deletes it. Keychain items survive deleting the app on iOS, so clear it before handing the phone on.
- It is sent only to `https://api.openai.com/v1/responses`. `API_BASE_URL` is ignored and redirects are never followed.
- Errors carry only a category and HTTP status. A 401/403 deletes the saved key and asks for re-entry; a rate limit or timeout keeps it.

**Built-in key (private demo phone only).** To skip typing, put the key in `apps/mobile/dart_defines.local.json` (git-ignored via `*.local.json`):

```json
{ "API_MODE": "live", "OPENAI_API_KEY": "sk-..." }
```

Then build with `flutter run --profile --dart-define-from-file=dart_defines.local.json -d <iphone>`. The key screen says **Key built into this app**, and the built-in key wins over a saved one. **Clear key** only lasts until relaunch; rebuild without the file to remove it. Anyone with the installed app can extract a built-in key, so never share such a build and revoke the key after the demo.

Never put a key in source, assets, SQLite or preferences. The public beta will use a proxy.

## First run on a physical iPhone

1. Open `ios/Runner.xcworkspace` in Xcode → **Runner** target → **Signing & Capabilities** → pick your **Team**. A free personal team works, but its builds expire after 7 days.
2. If `uz.packcheck.app` is already taken under your team, change the bundle ID there.
3. On the iPhone: Settings → Privacy & Security → **Developer Mode** on, then trust the developer certificate after the first install.
4. Run `flutter run -d <iphone>` to launch the scripted preview.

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
    │   ├── application/ # session controller and speech
    │   ├── data/   # capture, SQLite and offline preview
    │   └── ui/     # scan, checklist, alert, final check and verified screens
    ├── vision/     # VisionClient: scripted fake, local receipt OCR, direct OpenAI client, key storage and UI
    └── local_matching/  # on-device MobileCLIP-S0 trial (plan item 16), test only
        ├── domain/      # CatalogIndex (vectors + top-3 search), run stats
        ├── data/        # preprocessing, 21 reference views, ONNX encoder, model download, files, JSONL log
        ├── application/ # index sync, MatchingLab controller
        └── ui/          # lab screen (portrait), live camera test (landscape)
```

In fake mode, packing mode replays the demo from `PackCheck-Demo.pdf`. Tap the right side of the screen to go forward and the left side to go back. Long-press anywhere to return to the home screen.

Switch between merchant and packing mode with `context.go(...)`, not `push`. Each mode's page locks its orientation when it is built.

## Packing engine

`features/packing/domain/engine/` has no Flutter imports. Feed it `FrameObservation`s in capture order and apply the returned effects (count changes, alerts, label checks, verification). `test/features/packing/engine/` replays the 11 P0 clips as scripted observations.

One rule is narrower than README §6: a packed item counts as **removed** only when a pickup starts over the bag. Otherwise a second unit of the same product carried in would look like the first one taken out.

## On-device matching lab (test only)

Home → **On-device matching (test)** runs [mobile plan item 16](../../docs/mobile-plan.md#7-on-device-catalog-matching) on iOS and Android. Its results go only to the screen and a log file. They never change an order.

1. **Model.** Run `tool/fetch_model.sh` before building to bundle the model (the `.onnx` file is git-ignored). Without it, tap *Download model*. This fetches the MobileCLIP-S0 image encoder (ONNX, fp32, 45.5 MB) from Hugging Face. The URL is pinned to a commit and the file is checked by SHA-256. To work offline, copy `mobileclip_s0_vision_fp32.onnx` into the app's Documents folder (Finder → iPhone → Files) and reopen the lab. *CPU* and *Accelerated* (Core ML on iOS, XNNPACK on Android) each get their own index.
2. **Packaging photos.** The lab has a separate catalog that starts empty. Tap **Add** and provide a name and one clear photo on a plain background for each product.
3. **Build index.** Each photo becomes the central 60% view plus 20 deterministic variations (rotation, shift, zoom, tilt, appearance). Each view is encoded as one 512-value vector. Only the vectors are stored, one file per merchant, encoder and preprocessing version. A rebuild re-encodes only changed photos.
4. **Test.**
   - *Photos* runs frames exported from recorded clips.
   - *Live* analyzes the white square of the camera image twice a second and shows the top three products, scores, lead, latency (median and p95) and dropped frames.
   - If the crop thumbnail looks sideways, use the rotate button.

Logs are JSONL files with one line per analyzed frame (`seq`, `ts`, top three with scores, lead, timings), plus battery level every minute:
- iOS: `Documents/local-matching/logs/`
- Android: `adb pull /sdcard/Android/data/uz.packcheck.packcheck/files/local-matching/logs`

iOS needs 16.0 or later and uses Swift Package Manager for ONNX Runtime. The speech plugin uses CocoaPods alongside Swift Package Manager.
