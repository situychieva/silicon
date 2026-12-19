# PackCheck mobile (Flutter, iPhone)

The app includes live packing and local restaurant inventory. The [v0 mobile plan](../../docs/mobile-plan.md) covers merchant setup, the local Dart engine, SQLite and [direct OpenAI vision calls](../../README.md#vision-client) on one private demo phone.

## Run

```sh
cd apps/mobile
flutter pub get

# Private demo build with the OpenAI key (see "Vision key" below).
flutter run --profile --dart-define-from-file=dart_defines.local.json -d <iphone>
```

Receipt scans, manual orders and checks work offline without a key. The app uses OpenAI for packing frames, label checks and menu imports. SQLite stores order state.

### Live rehearsal

1. Open **Restaurant & menu**. Inventory starts empty. Tap **Add**, enter a product name and take or choose a clear packaging photo. Tap **Apply**, then **Save**. The restaurant name is optional. Every sampled frame includes the full catalog and available compact references.
2. For AI import, use a build with the key built in (see below). Select menu screenshots or photograph pages, then read them together. Check flagged prices and variants. **Save** commits the reviewed inventory. Finish an active order before editing the catalog.
3. Open **Start packing** in landscape or portrait. The camera follows the screen as it turns. Center a light [printed receipt](#on-device-receipts) in the guide. Automatic capture uses a local brightness, print and motion heuristic. Use **Capture now** if it misses. Remove and reposition a rejected receipt or choose **Manual order**.
4. During packing, preview samples are taken at about 4 fps. Every other sample is encoded off the UI thread at up to 960 px and sent for analysis. The header shows capture-to-ordered-result latency. The debug console reports speech latency and token counts. A five-second delay pauses recognition. Check the bag before retrying.
5. Use **Finish** for missing or uncertain items. Confirm one unit at a time. With no key, use **Finish** to check the scanned order manually. Verified orders appear in **Order history**. Use a fresh receipt number for each rehearsal. Numbers remain reserved in this installation.
6. **Replay packing photos** uses a separate in-memory order. Enter an order, then select consecutive frames in order at two frames per second. This sends the selected images to OpenAI and leaves real orders untouched.

Run `flutter test integration_test/manual_order_test.dart -d <simulator>` for the keyless inventory and packing smoke test. The scripted tests do not establish recognition accuracy. Rehearse on physical hardware with labeled footage before relying on automatic checks.

### On-device receipts

Keep the whole receipt inside the guide. The app crops landscape photos around the guide with a margin before scaling to at most 3072 pixels on the longest side. It runs [Apple Vision](https://developer.apple.com/documentation/vision/recognizing-text-in-images) on iOS or [bundled ML Kit text recognition](https://developers.google.com/ml-kit/vision/text-recognition/v2/android) on Android (Latin script). The model needs no setup, key or network. Dart matches the text against the local catalog. A failed scan never uploads the still. With a key, **subsequent packing frames can show the paper** if it stays in view.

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

On iOS, the scanner also reads Russian delivery invoices with a `Наименование К-во Цена Сумма` table. It uses the number beside `Заказ`, ignores the external delivery reference and pairs each product with the following `шт` or `порц` quantity row. Free items count toward the required `Количество блюд` total.

Run `flutter test integration_test/local_receipt_test.dart -d <device>` for a keyless native OCR smoke test on a generated two-column JPEG.

### Vision key

The app has no key-entry screen: the [temporary key](../../README.md#private-demo-key) is built into the private demo build. Put it in `apps/mobile/dart_defines.local.json` (git-ignored via `*.local.json`):

```json
{ "OPENAI_API_KEY": "sk-..." }
```

Then build with `flutter run --profile --dart-define-from-file=dart_defines.local.json -d <iphone>`. Without a built-in or saved key, only the cloud features stay paused.

- It is sent only to `https://api.openai.com/v1/responses`. `API_BASE_URL` is ignored and redirects are never followed.
- Errors carry only a category and HTTP status. A 401/403 pauses live calls until relaunch; a rate limit or timeout keeps the key.
- A key saved in the Keychain by an older build is still loaded when the build has none. It is deleted on a 401/403.
- Anyone with the installed app can extract a built-in key, so never share such a build and revoke the key after the demo. To change it, edit the file and rebuild.

Never put a key in source, assets, SQLite or preferences. The public beta will use a proxy.

## First run on a physical iPhone

1. Open `ios/Runner.xcworkspace` in Xcode → **Runner** target → **Signing & Capabilities** → pick your **Team**. A free personal team works, but its builds expire after 7 days.
2. If `uz.packcheck.app` is already taken under your team, change the bundle ID there.
3. On the iPhone: Settings → Privacy & Security → **Developer Mode** on, then trust the developer certificate after the first install.
4. Run `flutter run --profile --dart-define-from-file=dart_defines.local.json -d <iphone>`.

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
    │   ├── data/   # capture, camera frame buffers and SQLite
    │   └── ui/     # scan, checklist, alert, final check and verified screens
    └── vision/     # VisionClient: local receipt OCR, direct OpenAI client, built-in key, Keychain fallback
```

Switch between merchant and packing mode with `context.go(...)`, not `push`. Each mode's page locks its orientation when it is built.

## Packing engine

`features/packing/domain/engine/` has no Flutter imports. Feed it `FrameObservation`s in capture order and apply the returned effects (count changes, alerts, label checks, verification). `test/features/packing/engine/` replays the 11 P0 clips as scripted observations.

One rule is narrower than README §6: a packed item counts as **removed** only when a pickup starts over the bag. Otherwise a second unit of the same product carried in would look like the first one taken out.

## iOS

iOS needs 16.0 or later. Plugins resolve through Swift Package Manager where they support it; the speech plugin uses CocoaPods alongside it.
