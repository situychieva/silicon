# PackCheck mobile (Flutter, iPhone)

The current iPhone scaffold has a portrait home screen and a scripted landscape packing preview. The [v0 mobile plan](../../docs/mobile-plan.md) covers merchant setup, the local Dart engine, SQLite and [direct OpenAI vision calls](../../README.md#vision-client) on one private demo phone.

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

A bad value fails at launch. The app never silently falls back to fake data. Packing mode in `live` still only displays the waiting screen; the engine and vision client below are not wired to the camera yet.

### Vision key (`API_MODE=live`)

`live` binds the direct OpenAI client. Enter the [temporary key](../../README.md#private-demo-key) at runtime: Home → **Vision key**. Stop mirroring and recording first.

- The field is masked and cleared on submit. The key stays in memory only and is gone after relaunch.
- It is sent only to `https://api.openai.com/v1/responses`. `API_BASE_URL` is ignored and redirects are never followed.
- Errors carry only a category and HTTP status. A 401/403 drops the key and asks for re-entry; a rate limit or timeout keeps it.

Never put a key in source, `--dart-define`, assets or saved settings. The public beta will use a proxy.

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
    ├── home/       # placeholder, replaced by restaurant setup (PR #3)
    ├── packing/
    │   ├── domain/ # PackingView: one class per packing screen
    │   │   └── engine/ # pure Dart rules (README §6), receipt checks, frame sequencer, label matching
    │   ├── data/   # fake demo script (the 11 slides of PackCheck-Demo.pdf)
    │   └── ui/     # scan, checklist, alert, final check and verified screens
    ├── vision/     # VisionClient: scripted fake, direct OpenAI client, memory-only key, key screen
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
2. **Packaging photos.** On first launch the lab loads a 12-product demo catalog (`assets/demo_catalog/`, MIT-licensed Grocery Store Dataset photos) and builds its index. *Load demo catalog* restores it. Add your own with one clear photo per variant on a plain background.
3. **Build index.** Each photo becomes the central 60% view plus 20 deterministic variations (rotation, shift, zoom, tilt, appearance). Each view is encoded as one 512-value vector. Only the vectors are stored, one file per merchant, encoder and preprocessing version. A rebuild re-encodes only changed photos.
4. **Test.**
   - *Photos* runs frames exported from recorded clips.
   - *Live* analyzes the white square of the camera image twice a second and shows the top three products, scores, lead, latency (median and p95) and dropped frames.
   - If the crop thumbnail looks sideways, use the rotate button.

Logs are JSONL files with one line per analyzed frame (`seq`, `ts`, top three with scores, lead, timings), plus battery level every minute:
- iOS: `Documents/local-matching/logs/`
- Android: `adb pull /sdcard/Android/data/uz.packcheck.packcheck/files/local-matching/logs`

iOS needs 16.0 or later and uses Swift Package Manager for ONNX Runtime. This is set in `pubspec.yaml`, so no Podfile is needed.
