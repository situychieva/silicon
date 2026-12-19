# PackCheck — Mobile plan (Flutter, iPhone)

Owner: Mobile (Developer 1). Source spec: `PackCheck-Hackathon-Plan.md`.

## 0. Working rules

- **Monorepo, one feature per PR into `main`.** Small PRs, merged fast.
- Branch: `mobile/<nn>-<feature>` (for example `mobile/03-menu-upload`). PR title prefix: `[mobile]`.
- Every PR must leave `main` runnable on the iPhone: `flutter analyze` clean, `flutter test` green.
- **Mock first.** Every feature ships with a fake repository so it can be demoed before the backend endpoint exists. Switching to the real API is a one-line config change, not a rewrite.
- Mobile never calls OpenAI. All AI goes through the backend.
- **The backend owns the order state.** The packing screen renders server snapshots and does not count items itself.

## 1. Monorepo layout (proposal, agree with backend in PR #0)

```text
silicon/
├── apps/
│   ├── mobile/            # Flutter app (us)
│   └── backend/           # FastAPI + AI (Dev 2, Dev 3)
├── contracts/             # Shared source of truth
│   ├── api.md             # REST endpoints + JSON shapes (later: exported openapi.json)
│   └── ws-packing.md      # WebSocket message types
├── fixtures/              # Sample menus, receipts, short recorded footage (small files only)
├── docs/
└── .github/workflows/
    ├── mobile.yml         # paths: apps/mobile/**  → flutter analyze + test
    └── backend.yml        # paths: apps/backend/** → pytest
```

Path-filtered CI keeps mobile PRs from waiting on backend tests, and the reverse. `mobile.yml` lands with PR #1, once there is a Flutter project to check.

## 2. App architecture

| Concern | Choice |
|---|---|
| State | Riverpod (`flutter_riverpod`, no codegen to save build time) |
| Navigation | `go_router`, with orientation set per route |
| HTTP | Dio, multipart for menu images |
| Live | `web_socket_channel` |
| Capture | `image_picker` (gallery multi-select + camera), `camera` (continuous stream) |
| Feedback | `flutter_tts`, `HapticFeedback`, `audioplayers` for beeps |
| Screen | `wakelock_plus` in packing mode |
| Local | `shared_preferences` for `merchant_id` and API base URL (no auth in the MVP) |
| Config | `--dart-define=API_MODE=fake\|live` and `--dart-define=API_BASE_URL=http://<mac-ip>:8000` |

```text
apps/mobile/lib/
├── main.dart
├── app/                 # router, theme, env config, orientation helpers
├── core/
│   ├── api/             # Dio client, error mapping, API models
│   ├── ws/              # packing socket with reconnect and heartbeat
│   └── feedback/        # FeedbackService: visual + TTS + haptic + sound per event
└── features/
    ├── onboarding/      # restaurant name
    ├── menu_import/     # picker batch, upload, progress polling
    ├── catalog/         # review, inventory, product edit, packaging photos
    ├── packing/         # camera, frame streaming, checklist, alerts, verification
    └── orders/          # history (P1)
```

Each feature has `data/` (a repository interface with `Fake…` and `Http…` implementations), `domain/` (plain Dart models) and `ui/`.

## 3. Contracts with backend

The drafts live in [`contracts/api.md`](../contracts/api.md) and [`contracts/ws-packing.md`](../contracts/ws-packing.md). Sign them off with backend by hour 2.

What mobile relies on most:

- `POST /menu-imports` returns at once, and `GET /menu-imports/{id}` reports **real** progress counts.
- `POST /menu-imports/{id}/confirm` takes an `Idempotency-Key`, so a retried save creates no duplicates.
- The WebSocket `state` message is a **full snapshot**, so the UI only renders it and has nothing to reconcile. `event` and `alert` messages trigger feedback (sound, voice, haptics).
- Reconnecting to the same session gets the current `state` right away.

## 4. PR sequence

Hours follow the spec's schedule. "Backend dep" lists what we need merged on their side before the PR can switch from fake to live.

| # | PR | Scope | Backend dep | Target |
|---|---|---|---|---|
| 0 | **Monorepo skeleton** | Root README, `.gitignore`, `apps/`, `contracts/` with the drafts above, path-filtered CI | none (coordinate) | 0–1h |
| 1 | **Flutter scaffold** | `flutter create apps/mobile` (iOS only), bundle ID and signing, Riverpod, go_router, theme, env config, Dio client, `Info.plist` camera and photo permissions, **App Transport Security exception + Local Network permission** (plain `http`/`ws` to the Mac on the LAN), runs on the iPhone | — | 0–2h |
| 2 | **Frame-capture spike** | Camera stream → 4 fps throttle → downscale to about 960 px → JPEG in an isolate. Measure ms per frame on the device. If too slow, use a small Swift channel (`CIImage` → `jpegData`) instead. Throwaway debug screen. | — | 0–2h, in parallel with #1 |
| 3 | **Restaurant setup** | Welcome screen, name field, `POST /merchants`, persist `merchant_id`, route to import or inventory | `/merchants` | 2–3h |
| 4 | **Menu image batch** | Gallery multi-select + camera, thumbnail grid, remove, retake, add more, mixed sources. **Always re-encode to JPEG** (iPhone photos are HEIC by default) | — | 2–4h |
| 5 | **Upload + progress** | Multipart upload with progress, poll the import, live counters, `RetryRequired` state + retry | `/menu-imports`, `GET` | 3–4h |
| 6 | **Catalog review** | Grouped by category, inline edit of name and price, remove, add, "needs attention" filter, conflicting-price flag, photo placeholder, single-action confirm with **one idempotency key per import, persisted across app restarts** | `/confirm`, `/products` | 4–6h |
| 7 | **Inventory + packaging photos** | Inventory list, product edit, menu vs package photo side by side, take or replace photo | `PATCH /products`, `/products/{id}/images` | 5–6h |
| 8 | **Packing shell** | Landscape lock, wakelock, live preview, `POST /sessions`, recover with `GET /sessions/{id}` | `/sessions` | 6–7h |
| 9 | **Frame streaming** | `FrameSource` interface (camera, or bundled recorded frames for the demo fallback), WebSocket send, reconnect with backoff, connection indicator, stop streaming on background | WS endpoint | 7–9h |
| 10 | **Live checklist** | Header (order number, progress bar, n/N), adaptive remaining list: grouped counters, completed rows removed, overflow "+N", large photos when 1–2 product types remain, optional full receipt view, no scrolling | WS `state` | 9–12h |
| 11 | **Alerts + feedback** | Wrong-product screen (photo → photo), extra, missing, uncertain, and `FeedbackService` implementing the spec's feedback table (color, TTS, haptic, beep), with debounce so alerts don't stack | WS `event` and `alert` | 12–15h |
| 12 | **Verification loop** | Finish → `POST /verify`, blocked-with-reason screen, manual resolve via `/correct`, green verified screen, auto-reset for the next receipt | `/verify`, `/correct` | 13–15h |
| 13 | **End-to-end integration** | Switch all features to live, fix contract drift, run the spec's demo script on device | all | 15–18h |
| 14 | *(P1)* Order history | `/orders` list + detail | `/orders` | after freeze only if green |
| 15 | **Demo polish** | Fake-mode demo script, recorded-footage mode, AirPlay check (iOS screen mirroring; nothing to build), copy and typography | — | 18–21h |

**Feature freeze at hour 18.** After that, only bug fixes and demo PRs.

### Mobile-side rules (from the review of PR #0)

- Uploads are always JPEG. The picker re-encodes, so the backend never sees HEIC.
- The confirm idempotency key is generated once per import and stored locally, so a crash or relaunch mid-save cannot duplicate the catalog.
- WebSocket and REST models parse defensively. Every id or URL that can be missing for some `kind` is nullable in Dart, and an unknown `type` or `kind` is logged and ignored, never thrown.
- Product images for alerts are looked up from the locally cached `/products` list by `product_id`, so the app doesn't depend on the alert carrying a URL.

## 5. Risks and decisions

| Risk | Mitigation |
|---|---|
| Converting camera frames to JPEG in Dart is too slow at 4 fps | PR #2 spike measures it on the device in hour 0–2. Fallback: native Swift encoder through a method channel |
| Backend not ready when the UI is | Fake repositories in every PR. Fake WS replays a scripted demo order (the spec's 5-item scenario) |
| Wi-Fi at the venue | `API_BASE_URL` is configurable at runtime from a hidden debug screen. Option to hotspot from the Mac |
| Live recognition is unreliable | `FrameSource` can replay pre-extracted JPEG frames from recorded wearable footage through the same pipeline |
| Mixed orientations | Portrait for merchant routes, landscape-locked for packing routes, set in the router |
| Uzbek TTS voice is missing on iOS | Spoken alerts in English (or Russian). Product names come from the catalog as-is |
| iOS signing | Free personal team works for 7 days. Confirm the bundle ID and team before PR #1 |

## 6. Mobile acceptance checklist (from spec §13)

- [ ] Restaurant onboarded on device (hour 6 milestone)
- [ ] Multiple screenshots + camera photos in one batch, remove and retake work
- [ ] Progress shows real backend counts, and a failed image can be retried
- [ ] Review: edit, remove, add, save in one action. A retried save creates no duplicates
- [ ] Packing: checklist updates hands-free from WS state
- [ ] Wrong product → red screen + spoken warning + strong haptic within 5 s of the event (hour 15 milestone)
- [ ] Missing product blocks verification
- [ ] Large order fits without scrolling
- [ ] Camera or network interruption shows status and recovers the session
- [ ] Full demo script runs on device and through AirPlay (hour 18 milestone)
