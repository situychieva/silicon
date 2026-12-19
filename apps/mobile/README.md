# PackCheck mobile (Flutter, iPhone)

The iPhone app has two modes. Merchant mode (portrait) covers onboarding and inventory. Packing mode (landscape) is for the phone worn on the chest mount.
For the architecture and the PR sequence, see [`docs/mobile-plan.md`](../../docs/mobile-plan.md).

## Run

```sh
cd apps/mobile
flutter pub get

# Fake data (default). No backend needed.
flutter run

# Against the backend on your Mac (use the Mac's LAN IP, not localhost, on a real iPhone)
flutter run --dart-define=API_MODE=live --dart-define=API_BASE_URL=http://192.168.1.20:8000
```

| Define | Values | Default |
|---|---|---|
| `API_MODE` | `fake` \| `live` | `fake` |
| `API_BASE_URL` | absolute `http(s)://host:port` | `http://localhost:8000` |

A bad value fails at launch. The app never silently falls back to fake data.

## First run on a physical iPhone

1. Open `ios/Runner.xcworkspace` in Xcode → **Runner** target → **Signing & Capabilities** → pick your **Team**. A free personal team works, but its builds expire after 7 days.
2. If `uz.packcheck.app` is already taken under your team, change the bundle ID there.
3. On the iPhone: Settings → Privacy & Security → **Developer Mode** on, then trust the developer certificate after the first install.
4. `flutter run -d <iphone>`. The first time the app reaches the backend, iOS asks for **Local Network** access. Allow it.

Plain `http`/`ws` to the Mac is allowed through an App Transport Security exception in `ios/Runner/Info.plist` (hackathon only).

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
