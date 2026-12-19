# PackCheck — Mobile plan (Flutter)

Mobile (Developer 1) owns this plan. The [24-hour schedule](../README.md#3-schedule) and [receipt workflow](../README.md#7-order-source) target iPhone. The [local matching trial](#7-on-device-catalog-matching) covers iOS and Android after the demo.

## 0. Working rules

- **Monorepo, one feature per PR into `main`.** Small PRs, merged fast.
- Branch: `mobile/<nn>-<feature>` (for example `mobile/03-menu-upload`). PR title prefix: `[mobile]`.
- Every PR must leave `main` runnable on the iPhone: `flutter analyze` clean, `flutter test` green.
- **Mock first.** Every feature ships with a fake repository so it can be demoed before the backend endpoint exists. Switching to the real API is a one-line config change, not a rewrite.
- Only the backend calls OpenAI. The on-device experiment runs locally and leaves the live WebSocket stream unchanged.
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
| HTTP | Dio, multipart for receipt photos and menu images |
| Live | `web_socket_channel` |
| Capture | `image_picker` for menu images, `camera` for receipt stills and packing frames |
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
    ├── packing/         # receipt scan, manual fallback, streaming, checklist, alerts, verification
    └── orders/          # history (P1)
```

Each feature has `data/` (a repository interface with `Fake…` and `Http…` implementations), `domain/` (plain Dart models) and `ui/`.

## 3. Contracts with backend

The drafts live in [`contracts/api.md`](../contracts/api.md) and [`contracts/ws-packing.md`](../contracts/ws-packing.md). Sign them off with backend by hour 2.

### P0 packing session

1. Create a session with `POST /sessions` or recover it with `GET /sessions/{id}`. Connect its WebSocket. With `order: null` and `SEARCHING`, show "Place receipt beside bag". Watch the preview locally. When a receipt settles in the capture area, take one full-resolution JPEG automatically and upload it as `file` to `POST /sessions/{id}/receipt`.
2. Pause capture during upload and `READING`. After `MATCHED`, wait for the first `PACKING` state. Start the stream, show the checklist and say "Order 1042. Five items. Start packing." Announce each order ID only once. Include off-catalog items in the total even when hidden under "+N more".
3. On `FAILED`, keep packing paused. For `UNREADABLE` or `UNMATCHED` (ambiguous product or variant), ask the packer to reposition the receipt and offer full catalog entry via `POST /sessions/{id}/orders`. For `DUPLICATE`, wait for a different receipt. On a conflict or interrupted upload, recover the session before attempting another start.
4. On `VERIFIED`, stop streaming and show success. When the backend clears the order and returns to `SEARCHING`, wait for the previous receipt to leave view before scanning again.

The WebSocket `state` is a full snapshot. Render it on every change and reconnect. Resume an active order without scanning again. Use `event` and `alert` for sound, voice and haptics.

### Off-catalog items (P0)

- Key checklist rows by `line_id`. For `product_id: null`, show the receipt name, variant, quantity and a photo placeholder. Keep streaming normally while the backend [checks the package](../README.md#off-catalog-items-p0).
- On an unresolved `UNKNOWN`, show a yellow “Which item did you pack?” prompt. Offer all unfinished lines including hidden ones, with sizes visible and no preselection. Let the packer confirm one unit or choose “Nothing added”. Keep the camera running in `BLOCKED`.
- Use [`/correct`](../contracts/api.md#manual-confirmation-p0) with the discrepancy ID and the chosen `line_id` for a packed unit. Render the returned state. On a conflict, refresh the session. Finish requests `/verify` and shows any outstanding checks. Only `VERIFIED` shows success.

### P1 menu import

- `POST /menu-imports` returns at once, and `GET /menu-imports/{id}` reports **real** progress counts.
- `POST /menu-imports/{id}/confirm` takes an `Idempotency-Key`, so a retried save creates no duplicates.

## 4. PR sequence

Build in the order shown. Item numbers stay stable for links from the team plan. Use the seeded catalog for P0 and start menu import after the hands-free demo passes.

| # | PR | Scope | Backend dep | Target |
|---|---|---|---|---|
| 0 | **Monorepo skeleton** | Root README, `.gitignore`, `apps/`, `contracts/` with the drafts above, path-filtered CI | none (coordinate) | 0–1h |
| 1 | **Flutter scaffold** | `flutter create apps/mobile` (iOS only), bundle ID and signing, Riverpod, go_router, theme, env config, Dio client, `Info.plist` camera and photo permissions, runs on the iPhone | — | 0–2h |
| 2 | **Camera spike** | Test automatic full-resolution capture from the mount, then switch to 4 fps JPEGs at about 960 px. Measure encoding time in an isolate and use a Swift channel if too slow. | — | 0–2h, in parallel with #1 |
| 8 | **Packing shell and receipt** | Landscape, wakelock, preview, session recovery, automatic capture and upload. Add rescan and manual fallback after the first live match. | `/sessions`, `/sessions/{id}/receipt`, `/sessions/{id}/orders`, WS `receipt` | 2–5h, fallback 5–11h |
| 9 | **Frame streaming** | `FrameSource` for camera or recorded frames, WebSocket send during active orders, reconnect with backoff, connection indicator, stop in background | WS endpoint | 2–5h |
| 10 | **Live checklist** | Spoken start, order number, progress bar and n/N for the entire order. Render server-grouped lines in receipt order and use "+N more" for overflow. Reveal more lines as completed rows drop off. No scrolling. | WS `state` | 2–5h |
| 11 | **Alerts + feedback** | Wrong-product screen (photo → photo), extra, missing, uncertain, and `FeedbackService` implementing the spec's feedback table (color, TTS, haptic, beep), with debounce so alerts don't stack | WS `event` and `alert` | 5–11h |
| 12 | **Verification loop** | Automatic verification, green success screen and reset for the next receipt. Finish and per-line confirmation for uncertain or missed items. | WS `state`, `/verify`, `/correct` | 5–11h |
| 3 | **Restaurant setup** | Welcome screen, name field, `POST /merchants`, persist `merchant_id`, route to import or inventory | `/merchants` | 11–15h |
| 4 | **Menu image batch** | Gallery multi-select + camera, thumbnail grid, remove, retake, add more, mixed sources | — | 11–15h |
| 5 | **Upload + progress** | Multipart upload, poll until review, upload again on failure | `/menu-imports`, `GET` | 11–15h |
| 6 | **Catalog review** | Grouped by category, inline edit of name and price, remove, add, "needs attention" filter, conflicting-price flag, photo placeholder, single-action confirm with idempotency key | `/confirm`, `/products` | 11–15h |
| 7 | **Inventory + packaging photos** | Inventory list, product edit, menu vs package photo side by side. Capture or replace one [clear packaging photo](../README.md#packaging-photos) per variant. | `PATCH /products`, `/products/{id}/images` | 11–15h |
| 13 | **End-to-end integration** | Switch all features to live, fix contract drift, run the spec's demo script on device | all | 15–18h |
| 14 | *(P1)* Order history | `/orders` list + detail | `/orders` | after freeze only if green |
| 15 | **Demo polish** | Fake-mode demo script, recorded-footage mode, AirPlay check (iOS screen mirroring; nothing to build), copy and typography | — | 18–21h |
| 16 | **[On-device catalog matching](#7-on-device-catalog-matching)** | Build the reference index and compare local predictions with labeled clips on iOS and Android. | Existing catalog and frame stream | After demo |

**Feature freeze at hour 18.** Until the demo ends, only bug fixes and demo PRs.

## 5. Risks and decisions

| Risk | Mitigation |
|---|---|
| Converting camera frames to JPEG in Dart is too slow at 4 fps | PR #2 spike measures it on the device in hour 0–2. Fallback: native Swift encoder through a method channel |
| Backend not ready when the UI is | Fake WS replays receipt progress, packing, verification and reset for [demo orders](../README.md#1-the-demo-we-are-building-toward) of different sizes. Also simulate failed reads and duplicates. |
| Wi-Fi at the venue | `API_BASE_URL` is configurable at runtime from a hidden debug screen. Option to hotspot from the Mac |
| Live recognition is unreliable | `FrameSource` can replay pre-extracted JPEG frames from recorded wearable footage through the same pipeline |
| Mixed orientations | Portrait for merchant routes, landscape-locked for packing routes, set in the router |
| Uzbek TTS voice is missing on iOS | Spoken alerts in English (or Russian). Keep names and variants as supplied by the server |
| iOS signing | Free personal team works for 7 days. Confirm the bundle ID and team before PR #1 |

## 6. Mobile acceptance checklist

- [ ] Placing receipt #1042 starts the five-item checklist and spoken prompt without a tap. No packing frames are sent before the order arrives.
- [ ] An incomplete or ambiguous receipt starts no order. Repositioning and manual fallback both work.
- [ ] In fake and live modes, #1044 starts at 0/5. A clearly labeled Fanta ticks once after packing. With the size hidden, verification waits for confirmation.
- [ ] Two off-catalog sizes remain distinct across reconnect. Confirming one updates only its row. “Nothing added” leaves counts unchanged.
- [ ] Repeated scans and reconnects never restart the order or repeat the spoken prompt.
- [ ] The checklist updates hands-free from WS state.
- [ ] Wrong product → red screen + spoken warning + strong haptic within 5 s of the event
- [ ] Missing product blocks verification
- [ ] After verification, leaving the old receipt in view starts nothing. A new receipt starts the next order in the same session.
- [ ] Start an order with at least five distinct products in both fake and live modes. Check that progress includes lines hidden under "+N more" and verification waits for the last item.
- [ ] Camera or network interruption shows status and recovers the session
- [ ] Restaurant onboarded on device with a receipt matched against the saved catalog (P1)
- [ ] Multiple screenshots + camera photos in one batch, remove and retake work
- [ ] Progress shows real backend counts, and a failed upload can be repeated
- [ ] Review: edit, remove, add, save in one action. A retried save creates no duplicates
- [ ] Full demo script runs on device and through AirPlay (hour 18 milestone)

## 7. On-device catalog matching

Item 16 tests whether MobileCLIP-S0 can narrow the [full catalog](../README.md#on-device-catalog-matching) to three candidates while the packer works. Start with recorded frames, then run beside the live stream with local results visible only in the test log. Keep the current REST and WebSocket contracts.

### Build the index during onboarding

1. **Mobile** uses the same encoder weights and preprocessing on both platforms. Check that the same packaging photos give the same product rankings on iPhone and Android before testing live capture.
2. For each approved packaging photo from item 7, encode the original view and the [20 deterministic variations](benchmarks/packaging-2026-12-19.md#reference-views) in the background. Keep each normalized 512-value vector with its product ID. Discard the temporary images. At 100 products with one photo each, the vectors alone take about 4.1 MiB (`100 × 21 × 512 × 4` bytes).
3. Separate indexes by merchant, encoder and preprocessing version. Replace a product's vectors when its packaging photo changes and remove deleted products. Skip missing or stale references. A failed rebuild must leave packing and the server fallback available.

### Compare against the live path

- **Mobile** crops each item in hand and runs one encoding per crop at the planned two analyzed frames per second. Score each product by its highest cosine similarity across views. Log the top three distinct product IDs, scores and lead over second place against the frame sequence number. Never filter by the order.
- **AI** labels the [packing clips](../README.md#the-clip-set) independently of Terra. Compare the original photo, four zoom variations and all 20 variations on identical pickups. Separately test whether reading visible label text resolves close variants. Keep unseen products, empty hands, covered sizes and withdrawals in the evaluation.
- **Backend** continues to make all packing decisions. Preserve the [two-frame checks and manual fallback](../README.md#off-catalog-items-p0) for unknowns. A local shortlist cannot establish that a pickup crossed the bag opening.

### Before using predictions in live decisions

- [ ] On each device, report index build time, storage, sustained frame rate, median and p95 time from capture to shortlist, dropped frames, battery use and thermal behavior over a 30-minute run.
- [ ] Set similarity and lead cutoffs on separate calibration clips. On unseen wearable clips, report top-1 and top-3 accuracy for known items, false matches for unknowns, correct accepts and manual checks. Count by pickup so repeated views of one item cannot inflate accuracy.
- [ ] Replay any proposed change to counting inputs against all eleven P0 clips. Require zero false automatic matches, zero incorrect verifications and spoken alerts within the [team targets](../README.md#targets). Keep Terra and packer confirmation in place if these checks fail. Agree any new message shape before connecting local predictions to backend decisions.
