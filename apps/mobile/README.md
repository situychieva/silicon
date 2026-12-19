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

A bad value fails at launch. The app never silently falls back to fake data. Currently `live` only displays the waiting screen.

The planned private demo will use a [temporary key entered at runtime](../../README.md#private-demo-key) and a fixed OpenAI endpoint. It will ignore `API_BASE_URL` for direct OpenAI calls. Keep keys out of source, build flags and saved settings. The public beta will use a proxy.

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
    └── packing/
        ├── domain/ # PackingView: one class per packing screen
        ├── data/   # fake demo script (the 11 slides of PackCheck-Demo.pdf)
        └── ui/     # scan, checklist, alert, final check and verified screens
```

In fake mode, packing mode replays the demo from `PackCheck-Demo.pdf`. Tap the right side of the screen to go forward and the left side to go back. Long-press anywhere to return to the home screen.

Switch between merchant and packing mode with `context.go(...)`, not `push`. Each mode's page locks its orientation when it is built.
