# PackCheck — Mobile plan (Flutter)

For the [private v0 demo](../README.md#3-schedule), one iPhone runs the packing session and calls OpenAI directly. A laptop is optional for screen mirroring. The [roadmap](../README.md#16-roadmap) moves API access behind a proxy for the public beta and targets [on-device recognition](#7-on-device-catalog-matching) for production.

## 0. Working rules

- Keep each feature small and leave `main` runnable on iPhone. Use `mobile/<nn>-<feature>` branches and the `[mobile]` title prefix. Run `flutter analyze` and `flutter test`.
- The app has no offline preview mode. Test real counting with scripted observations through the same Dart engine as live packing. Never switch a failed live run to fake data.
- Use a [temporary key built into the private build](../README.md#private-demo-key) on the developer's demo phone. Keep this build private. No PackCheck sign-in, proxy, remote session or server database in v0.
- One Riverpod controller owns the session. Screens render `PackingView` and send actions to the controller. Only the pure Dart engine changes counts or decides verification.

## 1. Monorepo layout

| Path | Work |
|---|---|
| `apps/mobile/` | Flutter UI, local data, packing engine, vision client and tests |
| `apps/backend/` | Reserved for the v1 public beta proxy. No v0 work. |
| `fixtures/` | Small samples of menu images, receipts and wearable footage |
| `.github/workflows/mobile.yml` | Flutter formatting, analysis and tests |

## 2. App architecture

| Concern | v0 plan |
|---|---|
| Navigation | `go_router` with portrait merchant routes and packing routes that turn to landscape or portrait |
| Capture | `image_picker` for menus and packaging, `camera` for receipt stills and packing frames, `wakelock_plus` while packing |
| Vision | Riverpod provides a [`VisionClient`](../README.md#vision-client). The live implementation reads receipts on device and uses a dedicated Dio client for OpenAI frame, label and menu requests. Scripted tests inject a fake. |
| Local data | Start with an empty SQLite catalog. Save products locally and keep packaging photos in app storage. |
| Rules | Pure Dart consumes validated observations, timer ticks and manual actions. It returns updated state and feedback events. |
| Session | Riverpod serializes changes, persists them in SQLite and exposes the current view. Keep session state independent of the screen lifecycle. |
| Feedback | Native iOS speech through `flutter_tts`, `HapticFeedback` and short sounds. Play once per event, never on a widget rebuild. |
| Config | The app always runs live. The private build takes the key from `dart_defines.local.json` at build time; there is no key-entry screen. The direct client ignores the scaffold's configurable `API_BASE_URL`. |

Keep the engine in `features/packing/domain/` free of Flutter, SQLite and HTTP dependencies. Put the camera and replay sources, session storage and observation adapters behind interfaces. Keep the existing `packingViewProvider` as the screen's entry point. Replace the live waiting placeholder with views derived from the local session.

## 3. Packing session and vision requests

### Private live mode

- Before mirroring, the developer enters the temporary key in a masked field. Clear the field on submission and save the key in the Keychain (this device only), separate from the SQLite packing session. Load it before the first screen. Provide a clear action that deletes it.
- `OpenAiVisionClient` attaches authorization only to requests to `https://api.openai.com/v1/responses`. Disable redirects and keep headers, image bodies and raw request errors out of logs and crash reports. Record only timing, usage and sanitized error categories.
- If the key is missing or rejected, pause cloud recognition and preserve local receipt scans and manual checks. Request private re-entry before the next call. A rate limit or timeout should pause or back off without discarding a valid key.
- For v1, replace the Riverpod binding with `ProxyVisionClient` and remove the direct client and key input from distributed builds. Keep the same four operations, typed results and packing engine.

### Starting and resuming an order

1. Open the local session. If there is an active order, restore its number, line IDs, quantities, counts and unresolved checks from SQLite. Skip the receipt scan and start announcement on resume. After a cold start, wait for key entry before making any live requests.
2. Otherwise show "Place receipt beside bag". When a receipt settles in the preview, capture one full-resolution JPEG and run [local receipt OCR](../apps/mobile/README.md#on-device-receipts) without uploading the still. Pause further scans until it finishes. Discard replies from abandoned scans.
3. Validate the [whole receipt](../README.md#7-order-source) locally. Ask for a rescan on unreadable or ambiguous text. Manual entry for a complete catalog order uses the same validation and duplicate checks.
4. Save the active order and reserve its printed number in the same transaction. Reject reuse within this session, even after verification. Announce the number and total units once. Begin analyzing frames only with a key.
5. On verification, stop frame requests, clear the active order and retain its used number. Show success and wait for the old receipt to leave view before scanning again.

### Live observations and recovery

- Use a `FrameSource` for either camera or recorded JPEGs. Capture at 4 fps and select 2 fps locally during active packing. Send one `frame` request per selected JPEG with full-catalog references. Keep the extracted order out of both frame and label requests.
- Associate each request with the local order and capture sequence. Allow concurrent requests, bound outstanding work and apply results in capture order. A missing or failed frame breaks consecutive evidence. Never count a timeout as a dropped item.
- Feed observations into the [packing rules](../README.md#the-rules). Save counts, open alerts and pending checks with the active order. On camera or network interruption, show the problem, pause automatic decisions and retain progress. Stop camera work in the background.
- On resume, discard old in-flight results and partial pickup evidence. Require a manual check for an interrupted pickup or a visibility gap over three seconds. A restored unresolved check still blocks verification. Resume from fresh frames without replaying sounds.

### Off-catalog items and corrections

- Key rows by stable `line_id`. For `product_id: null`, show the printed name, variant, quantity and a photo placeholder. Keep analyzing frames while the [two-frame label check](../README.md#off-catalog-items-p0) runs.
- Send one `label` request per eligible pickup. Apply its result only to the original order and pickup, within four seconds of first seeing it over the bag. A label match still requires evidence of packing. Ignore late replies after withdrawal, correction, timeout, interruption or reset.
- For `UNKNOWN`, show “Which item did you pack?” with all unfinished lines, including hidden rows and sizes, and no preselection. Confirm one unit on one line or choose “Nothing added”. Resolve a check at most once.
- Finish moves pending checks to manual review. Only show success when every line is complete and no discrepancy remains.

### P1 menu import

Send the [menu batch](../README.md#8-menu-import) in one `menu` request. Show a busy indicator while waiting, then review the returned drafts. A failed request leaves the batch available for retry and the existing catalog intact. Save approved changes once in a local transaction. Link new packaging photos to the correct variant on disk.

## 4. PR sequence

Build in the order shown. Item numbers stay stable for links from the team plan. The UI and engine owners work in parallel on items 8–12. Add the rehearsal products in **Restaurant & menu** before the hands-free demo.

| # | Work | Scope | Target |
|---|---|---|---|
| 0 | Vision interface | Agree on the four `VisionClient` operations with the AI owner and prepare fixtures. | 0–1h |
| 1 | Private iPhone setup | Check signing and permissions. Wire masked key entry, the direct adapter and the fake provider. | 0–2h |
| 2 | Camera and data | Test full-resolution stills then 4 fps JPEG capture at about 960 px. Time a vision request through to a spoken test alert. Set up SQLite and prepare scripted observations in parallel. | 0–2h |
| 8 | Packing shell and receipt | Landscape preview, wakelock, session recovery, automatic capture, read, validation and duplicate guard. Add rescan and manual entry after the first match. | 2–5h, fallback 5–11h |
| 9 | Frame analysis | Camera and replay sources, local sampling, concurrent vision requests, ordering, interruption and recovery. | 2–5h |
| 10 | Live checklist | Dart counting and Riverpod views. Speak the start, show progress for the whole order, and reveal unfinished rows in receipt order with "+N more" for overflow. | 2–5h |
| 11 | Alerts and feedback | Wrong, extra, missing, unknown and blocked-view rules, label checks, full-screen alerts, speech, haptics and beeps. | 5–11h |
| 12 | Verification loop | Finish, manual corrections, automatic verification, success screen and reset. Exercise restart and late responses. | 5–11h |
| 3 | Restaurant setup | Store the restaurant name locally and route to import or inventory. | 11–15h |
| 4 | Menu image batch | Mix gallery screenshots and camera photos. Show thumbnails, remove, retake and add pages. | 11–15h |
| 5 | Menu extraction | One vision call, busy indicator, review or retry. | 11–15h |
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
| Key exposed during setup | Stop mirroring and recording before entry. Revoke an exposed key immediately. |
| OpenAI latency or upload limits | Test packing frames with the compact catalog and the menu batch directly from the phone. Measure capture-to-alert time. |
| Venue Wi-Fi fails | Try cellular. If vision is unavailable, keep manual review available and use the labeled backup video for the demo. |
| Live recognition is unreliable | Use recorded JPEGs through the same client and packing engine. Label the replay. |
| Uzbek voice is missing on iOS | Use English or Russian speech and keep the original product names and variants. |
| iOS signing | Confirm the bundle ID and team on the demo device in the first two hours. |

## 6. Mobile acceptance checklist

- [ ] Live mode reports configuration and request errors without switching to the script.
- [ ] No key is bundled, persisted, printed or included in error messages. The direct client never sends credentials to a custom base URL or redirect target.
- [ ] Missing or rejected keys stop live requests. After relaunch, local progress is available before private key entry. Re-entry resumes the same order without a second announcement.
- [ ] Placing receipt #1042 starts the five-item checklist and spoken prompt hands-free. No packing frames leave the phone before the order starts.
- [ ] Incomplete and ambiguous reads start no order. Repositioning and manual fallback both work.
- [ ] In scripted engine tests and live runs, #1044 starts at 0/5. A clearly labeled Fanta ticks once after packing. With the size hidden, verification waits for confirmation.
- [ ] Two off-catalog sizes remain distinct after restart. Confirming one updates only its row. “Nothing added” leaves counts unchanged.
- [ ] Repeat scans, retries and app restarts never duplicate orders, ticks or start announcements.
- [ ] The checklist updates hands-free. Progress includes hidden rows. A missing item or unresolved check blocks verification.
- [ ] A wrong product triggers a red screen, spoken warning and haptic within five seconds of reaching the bag.
- [ ] After verification, leaving the old receipt in view starts nothing. A new receipt starts the next order in the same session.
- [ ] Camera or network interruption preserves local counts. Out-of-order, stale and failed requests cannot cause false verification.
- [ ] All [eleven P0 clips](../README.md#the-clip-set) pass through the same engine as live capture.
- [ ] P1 import supports mixed images, removal, retake, retry, review and save without duplicates. Reopening the app preserves the catalog and photos. A receipt matches the edited catalog.
- [ ] Run the full script without a laptop, then through AirPlay by hour 18.

## 7. On-device catalog matching

The v0 test lab for this item was removed from the app on 2026-12-19. Rebuild it when the trial starts.

Item 16 tests whether MobileCLIP-S0 can narrow the [full catalog](../README.md#on-device-catalog-matching) to three candidates while the packer works. Start with recorded frames, then run beside the live stream with local results visible only in the test log. Use the same locally sampled frames as the live vision client.

### Build the index during onboarding

1. **Mobile** uses the same encoder weights and preprocessing on both platforms. Check that the same packaging photos give the same product rankings on iPhone and Android before testing live capture.
2. For each approved packaging photo from item 7, encode the original view and the [20 deterministic variations](benchmarks/packaging-2026-12-19.md#reference-views) in the background. Keep each normalized 512-value vector with its product ID. Discard the temporary images. At 100 products with one photo each, the vectors alone take about 4.1 MiB (`100 × 21 × 512 × 4` bytes).
3. Separate indexes by merchant, encoder and preprocessing version. Replace a product's vectors when its packaging photo changes and remove deleted products. Skip missing or stale references. A failed rebuild must leave packing and the cloud vision fallback available.

### Compare against the live path

- **Mobile** crops each item in hand and runs one encoding per crop at the planned two analyzed frames per second. Score each product by its highest cosine similarity across views. Log the top three distinct product IDs, scores and lead over second place against the frame sequence number. Never filter by the order.
- **AI** labels the [packing clips](../README.md#the-clip-set) independently of Terra. Compare the original photo, four zoom variations and all 20 variations on identical pickups. Separately test whether reading visible label text resolves close variants. Keep unseen products, empty hands, covered sizes and withdrawals in the evaluation.
- The **Dart engine** continues to make all packing decisions. Preserve the [two-frame checks and manual fallback](../README.md#off-catalog-items-p0) for unknowns. A local shortlist cannot establish that a pickup crossed the bag opening.

### Before using predictions in live decisions

- [ ] On each device, report index build time, storage, sustained frame rate, median and p95 time from capture to shortlist, dropped frames, battery use and thermal behavior over a 30-minute run.
- [ ] Set similarity and lead cutoffs on separate calibration clips. On unseen wearable clips, report top-1 and top-3 accuracy for known items, false matches for unknowns, correct accepts and manual checks. Count by pickup so repeated views of one item cannot inflate accuracy.
- [ ] Replay any proposed change to counting inputs against all eleven P0 clips. Require zero false automatic matches, zero incorrect verifications and spoken alerts within the [team targets](../README.md#targets). If these checks pass, trial local observations with cloud fallback for uncertain cases. Otherwise keep Terra and packer confirmation in place.
