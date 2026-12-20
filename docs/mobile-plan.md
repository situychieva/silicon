# PackCheck — Mobile plan (Flutter)

The [mobile app](../apps/mobile/README.md) runs the entire packing session on the phone. Receipts, menu pages and live frames use native text recognition. Packaging photos stay in app storage. A laptop is optional for screen mirroring.

## 0. Working rules

- Keep each feature small and leave `main` runnable on iPhone. Use `mobile/<nn>-<feature>` branches and the `[mobile]` title prefix. Run `flutter analyze` and `flutter test`.
- The app has no offline preview mode. Test real counting with scripted observations through the same Dart engine as live packing. Never switch a failed live run to fake data.
- Keep the camera and photo flows offline. Never send images or recognized text to a server, including after an OCR failure.
- One Riverpod controller owns the session. Screens render `PackingView` and send actions to the controller. Only the pure Dart engine changes counts or decides verification.

## 1. Monorepo layout

| Path | Work |
|---|---|
| `apps/mobile/` | Flutter UI, local data, packing engine, local OCR and tests |
| `apps/backend/` | No service to deploy for scanning or packing. |
| `fixtures/` | Small samples of menu images, receipts and wearable footage |
| `.github/workflows/mobile.yml` | Flutter formatting, analysis and tests |

## 2. App architecture

| Concern | v0 plan |
|---|---|
| Navigation | `go_router` with portrait merchant routes and packing routes that turn to landscape or portrait |
| Capture | `image_picker` for menus and packaging, `camera` for receipt stills and packing frames, `wakelock_plus` while packing |
| Vision | The `packcheck/text_ocr` channel passes one JPEG to Apple Vision or bundled ML Kit. Dart groups the returned boxes into rows and matches them locally. |
| Local data | Start with an empty SQLite catalog. Save products locally and keep packaging photos in app storage. |
| Rules | Pure Dart consumes validated observations, timer ticks and manual actions. It returns updated state and feedback events. |
| Session | Riverpod serializes changes, persists them in SQLite and exposes the current view. Keep session state independent of the screen lifecycle. |
| Feedback | Show progress, reminders and alerts on screen. Trigger `HapticFeedback` once per confirmation or alert, never on a widget rebuild. |

Keep the engine in `features/packing/domain/` free of Flutter, SQLite and HTTP dependencies. The screen reads `packingViewProvider` for live state.

## 3. Packing session and local OCR

### Starting and resuming an order

1. Open the local session. If there is an active order, restore its number, line IDs, quantities, counts and unresolved checks from SQLite. Skip the receipt scan on resume.
2. Otherwise show "Scan receipt". When a receipt settles in the preview, capture one full-resolution JPEG and run [local receipt OCR](../apps/mobile/README.md#on-device-receipts) without uploading the still. Pause further scans until it finishes. Discard replies from abandoned scans.
3. Read the [item list](../README.md#7-order-source) locally. Skip unclear rows and ambiguous matches. Ask for a rescan or manual entry if no usable items remain.
4. Assign each scan a local number. Manual orders require an unused number and valid catalog items. Save the active order and reserve its number in the same transaction. Show the number and total readable units on the checklist. Begin checking package labels.
5. On verification, stop label checks, clear the active order and retain its used number. Show success and wait for the old receipt to leave view before scanning again.

### Live labels and recovery

- Compare color and edge maps with the entire local photo catalog up to ten times per second. Two clear matches less than 700 ms apart identify a package. See the [video regression](../apps/mobile/README.md#replay-the-six-package-regression).
- While looking for a product, sample up to two JPEGs per second for local OCR. Two consecutive exact single-row matches in overlapping positions less than two seconds apart identify a catalog or off-catalog line. Ignore receipt details, ambiguous names and conflicting sizes. Partial matches only prompt the packer to show the full label.
- A stable match starts the [offline detector](../apps/mobile/README.md#offline-bag-entry-prototype) on that capture. YOLOE checks the bag and hand only during the transfer. One tracker follows the recognized crop behind the front fold. A confirmed release advances the line, including hidden lines. Identical units require a fresh clear interval and a new transfer.
- Stop tracking after release. Confirm wrong or extra items after putting them back. Reverse a count before verification with **Review → Remove a packed item → Remove one**.
- Save counts and open checks locally. Discard stale results after interruptions, corrections and order changes. **Review** remains available for missed items and camera failures. Check the bag after a long interruption.
- Verify automatically once all quantities are complete and no checks or transfers remain. Live and simulated observations use the same [packing rules](../README.md#the-rules).

### Off-catalog items and corrections

- Key rows by stable `line_id`. For `product_id: null`, show the printed name, variant, quantity and a photo placeholder.
- For `UNKNOWN`, show “Which item did you pack?” with all unfinished lines, including hidden rows and sizes, and no preselection. Confirm one unit on one line or choose “Nothing added”. Resolve a check at most once.
- **Review** opens checks for missing items and pending pickups. Only show success when every line is complete and no discrepancy remains.

### P1 menu import

Read the [menu batch](../README.md#8-menu-import) locally, one page at a time. Review each draft and remove headings before saving. A failed page leaves the batch available for retry and the existing catalog intact. Save approved changes once in a local transaction. Link packaging photos to the correct variant on disk.

## 4. PR sequence

Build in the order shown. Item numbers stay stable for links from the team plan. The UI and engine owners work in parallel on items 8–12. Add the rehearsal products in **Restaurant & menu** before the demo.

| # | Work | Scope | Target |
|---|---|---|---|
| 0 | Vision interface | Agree on OCR box fields and prepare fixtures. | 0–1h |
| 1 | Private iPhone setup | Check signing and permissions. Check native OCR with a generated JPEG. | 0–2h |
| 2 | Camera and data | Test full-resolution stills then 4 fps JPEG capture at about 960 px. Time local OCR and an on-screen test alert. Set up SQLite and prepare scripted observations in parallel. | 0–2h |
| 8 | Packing shell and receipt | Landscape preview, wakelock, session recovery, automatic capture, read, validation and duplicate guard. Add rescan and manual entry after the first match. | 2–5h, fallback 5–11h |
| 9 | Frame analysis | Camera frames, local label matching, interruption and recovery. | 2–5h |
| 10 | Live checklist | Dart counting and Riverpod views. Show progress for the whole order and reveal unfinished rows in receipt order with "+N more" for overflow. | 2–5h |
| 11 | Alerts and feedback | Wrong, extra, missing, unknown and blocked-view rules, label checks, full-screen alerts and haptics. | 5–11h |
| 12 | Verification loop | Optional review, corrections, automatic verification, success screen and reset. Exercise restart and late responses. | 5–11h |
| 3 | Restaurant setup | Store the restaurant name locally and route to import or inventory. | 11–15h |
| 4 | Menu image batch | Mix gallery screenshots and camera photos. Show thumbnails, remove, retake and add pages. | 11–15h |
| 5 | Menu extraction | Local OCR, busy indicator, review or retry. | 11–15h |
| 6 | Catalog review | Group by category, add, edit or remove products, flag conflicts and save once to SQLite. | 11–15h |
| 7 | Inventory and packaging | Edit products and capture or replace one [clear packaging photo](../README.md#packaging-photos) per variant. | 11–15h |
| 13 | Integration | Rehearse the whole live flow on the phone alone, then mirror it. | 15–18h |
| 14 | Order history (P1) | Optional local list and detail view if earlier P1 items and integration are complete. | Before freeze if time permits |
| 15 | Demo polish | Scripted preview, recorded-footage fallback, AirPlay check, copy and typography. | 18–21h |
| 16 | [On-device catalog matching](#7-on-device-catalog-matching) | Compare local predictions with labeled clips on iOS and Android. | Post-demo trial for v2 |

**Feature freeze at hour 18.** Until the demo ends, only bug fixes and demo polish.

## 5. Risks and decisions

| Risk | Mitigation |
|---|---|
| JPEG encoding is too slow | Measure in an isolate on the phone in the first two hours. Try a Swift encoder through a method channel if needed. |
| Label text is missing or ambiguous | Show the full label or use **Review** for a missed item. |
| OCR or camera fails | Show Retry and keep manual entry and **Review** available. |
| iOS signing | Confirm the bundle ID and team on the demo device in the first two hours. |

## 6. Mobile acceptance checklist

- [ ] With the phone offline, read a receipt, import a menu and check package labels with the live camera. No photos or text leave the phone.
- [ ] Placing receipt #1042 opens the five-item checklist hands-free.
- [ ] An item list alone starts an order. Unclear lines are skipped. If no items are usable, repositioning and manual fallback both work.
- [ ] On #1044 a full Fanta label counts once. A covered size or partial name alone never counts.
- [ ] Two off-catalog sizes remain distinct after restart. Confirming one updates only its row. “Nothing added” leaves counts unchanged.
- [ ] Concurrent scans, retries and app restarts never duplicate orders or ticks. Removing and presenting the receipt again after verification creates a new order.
- [ ] One appearance counts once across OCR and photo matching. Progress includes hidden rows. A missing item or unresolved check blocks verification.
- [ ] A unique catalog label absent from the order can show a warning without changing the count.
- [ ] After verification, leaving the old receipt in view starts nothing. A new receipt starts the next order in the same session.
- [ ] Camera interruption preserves local counts. Stale and failed reads cannot cause false verification.
- [ ] All [eleven P0 clips](../README.md#the-clip-set) have scripted engine tests.
- [ ] P1 import supports mixed images, removal, retake, retry, review and save without duplicates. Reopening the app preserves the catalog and photos. A receipt matches the edited catalog.
- [ ] Run the full script without a laptop, then through AirPlay by hour 18.

## 7. On-device catalog matching

The [MobileCLIP-S0 research build](../apps/mobile/README.md#mobileclip-s0-research-build) indexes nine views per new photo after catalog save, using the center crop, four zooms and four rotations. When packing opens, it fills gaps in the cache and compares the center of each sampled frame with the [full catalog](../README.md#on-device-catalog-matching). The top three candidates are available for evaluation. A clear winner in two recent frames identifies the package for bag entry verification.

### Further index experiments

1. **Mobile** uses the same encoder weights and preprocessing on both platforms. Check that the same packaging photos give the same product rankings on iPhone and Android before testing live capture.
2. For each approved packaging photo from item 7, encode the original view and the [20 deterministic variations](benchmarks/packaging-2026-12-19.md#reference-views) in the background. Keep each normalized 512-value vector with its product ID. Discard the temporary images. At 100 products with one photo each, the vectors alone take about 4.1 MiB (`100 × 21 × 512 × 4` bytes).
3. Separate indexes by merchant, encoder and preprocessing version. Replace a product's vectors when its packaging photo changes and remove deleted products. Skip missing or stale references. A failed rebuild must leave color matching and the checklist available.

### Compare against the live path

- **Mobile** crops each item in hand and runs one encoding per crop at the planned two analyzed frames per second. Score each product by its highest cosine similarity across views. Log the top three distinct product IDs, scores and lead over second place against the frame sequence number. Never filter by the order.
- **AI** labels the [packing clips](../README.md#the-clip-set) independently of the matcher. Compare the original alone, five zoom views, the current nine views and all 21 views on identical pickups. Separately test whether reading visible label text resolves close variants. Keep unseen products, empty hands, covered sizes and withdrawals in the evaluation.
- The **Dart engine** continues to make all packing decisions. Preserve the [two-frame checks and manual fallback](../README.md#off-catalog-items-p0) for unknowns. A local shortlist cannot establish that a pickup crossed the bag opening.

### Before using predictions in live decisions

- [ ] On each device, report index build time, storage, sustained frame rate, median and p95 time from capture to shortlist, dropped frames, battery use and thermal behavior over a 30-minute run.
- [ ] Set similarity and lead cutoffs on separate calibration clips. On unseen wearable clips, report top-1 and top-3 accuracy for known items, false matches for unknowns, correct accepts and manual checks. Count by pickup so repeated views of one item cannot inflate accuracy.
- [ ] Replay any proposed change to counting inputs against all eleven P0 clips. Require zero false automatic matches, zero incorrect verifications and on-screen alerts within the [team targets](../README.md#targets). Keep packer confirmation for uncertain cases.
