# PackCheck

AI-powered delivery packing assistant. A packer wears an iPhone on a neck mount. The app knows the order, watches the packing, and speaks up when a wrong item goes in or something is missing, before the bag is handed off. A merchant sets up by importing the menu they already have from screenshots or photos.

This README is the team plan for the 24 hours, version 2. It is ordered by risk: packing recognition is built and proven first, and menu import follows once the core works. [Section 15](#15-what-changed-from-version-1) lists what changed from version 1 and what that asks of each owner.

## Contents

1. [The demo we are building toward](#1-the-demo-we-are-building-toward)
2. [Scope](#2-scope)
3. [Schedule](#3-schedule)
4. [Who owns what](#4-who-owns-what)
5. [Hardware and props](#5-hardware-and-props)
6. [Packing recognition](#6-packing-recognition)
7. [Order source](#7-order-source)
8. [Menu import](#8-menu-import)
9. [App screens](#9-app-screens)
10. [Architecture and contracts](#10-architecture-and-contracts)
11. [Tests and targets](#11-tests-and-targets)
12. [Fallbacks](#12-fallbacks)
13. [Pitch](#13-pitch)
14. [Repository layout and how we work](#14-repository-layout-and-how-we-work)
15. [What changed from version 1](#15-what-changed-from-version-1)

---

## 1. The demo we are building toward

This flow is the definition of done for P0. The presenter can build an order from the full catalog. Neither the catalog nor the order has a fixed item limit.

**Example order.** One each of a cheeseburger, French fries, chicken nuggets, apple pie and Coca-Cola. A Sprite from the same catalog sits on the counter as the wrong item.

| Step | The packer | The app |
|---|---|---|
| 1 | Starts the order | Shows 0/5 items packed and the remaining lines |
| 2 | Puts the cheeseburger in the bag | Ticks it, short beep |
| 3 | Moves the Sprite toward the bag | Red screen, says "Sprite is not on this order" |
| 4 | Puts the Sprite back, or takes it out of the bag | Clears the alert |
| 5 | Packs the nuggets, apple pie and Coca-Cola one at a time | Ticks each item and reaches 4/5 |
| 6 | Pauses as if finished | After a few seconds says "French fries still missing" |
| 7 | Puts the fries in | Shows 5/5 and green "Order verified" |

For a different order, use a catalog product outside the order for the wrong-item alert and leave one ordered item until after the pause. Rehearse the chosen order with the full demo catalog. The target is 9 clean runs in 10 rehearsals.

In step 1 the order is entered in the app (P0) or read from the printed ticket beside the bag (P1).

The pitch has three parts:

1. **Set up a restaurant** from delivery-app screenshots, in under a minute. If menu import is not ready by the freeze, we start from a pre-loaded catalog and say so.
2. **Pack an order** with the script above.
3. **Why it matters**, in [section 13](#13-pitch).

---

## 2. Scope

### P0: must work live

1. Frames from the worn iPhone reach the backend (mobile plan items 1, 2, 8, 9).
2. The app recognizes any demo catalog product in the packer's hands, even when it isn't on the order.
3. The checklist updates on its own from server state (item 10).
4. Wrong, extra and missing items raise a spoken, full-screen alert (item 11).
5. An order can be started by hand from the catalog.
6. The order verifies itself when complete. Finish and manual confirmation are the escape hatch when a recognition is missed (item 12).
7. A recorded backup video of the full script.

For P0, load products and their packaging photos from a seed file. Adding a product to the seed makes it available for order entry and recognition without code changes. Menu import can wait until P1.

### P1: in this order, after the P0 script runs clean

1. Menu import from screenshots and photos, review, save (items 3 to 6).
2. Packaging photos taken in the app (item 7).
3. Order read from the printed ticket.
4. Recognize two or more units of the same product in one order.
5. Product photos cropped out of the menu images.
6. End-of-pack check of the whole clip ([section 12](#12-fallbacks)).
7. Order history (item 14).

### Cut or shrunk

| In version 1 | Now |
|---|---|
| Per-stage import progress, blur detection, per-image retry, adding pages to an import | One model request for all images, run in the background. An import is `PROCESSING`, then `REVIEW`. A failed import is uploaded again. |
| OpenCV contrast, perspective and blur preprocessing | None. The model reads photographed menus as they are. |
| Dedupe algorithm across screenshots | All images go in one request and the model returns one deduplicated list. |
| 16-frame windows, with the model judging `ADD` and `REMOVE` | One small question per frame. Counting is done by rules in code ([section 6](#6-packing-recognition)). |
| Removal and bag-closing detection by vision | Rules: a packed item seen in hand again is removed, and an idle timer says what is missing. |
| Receipt read from the video stream | Manual order entry first, then one full-resolution photo of the ticket ([section 7](#7-order-source)). |
| 12 tables, order history, aliases | Whatever storage satisfies the contract with the least code. No history in P0. |
| Three checklist layouts for large orders | Unfinished lines in receipt order, then "+N more". |

---

## 3. Schedule

"Items" are the numbered rows in [`docs/mobile-plan.md`](docs/mobile-plan.md).

| Hours | Mobile | AI | Backend | Done when |
|---|---|---|---|---|
| 0–2 | Scaffold running on the iPhone, frame-capture spike (items 1, 2) | Record about ten clips at chest height with real packaging. Run frames through the model with both prompt styles. Measure accuracy and request time. | WebSocket endpoint that accepts frames and sends a scripted `state`. Clip replay script. Seeded catalog. | The go/no-go below is answered |
| 2–5 | Packing shell, frame streaming, checklist on live `state` (items 8, 9, 10). A debug button starts the demo order. | Per-frame prompt and schema settled. Packaging reference photos taken. | Counting rules and order state. Manual order start. | A live frame from the worn phone ticks a line and the phone speaks |
| 5–11 | Alerts and feedback, verification loop, order entry screen (items 11, 12) | Tune on clips and live runs. Every live failure becomes a clip. | Idle reminder, removal rule, blocked-view rule. Then the menu-import endpoint. | The demo script passes five times in a row on the wearable, and the first backup video is recorded |
| 11–15 | Restaurant setup, menu batch, upload, review, packaging photos (items 3 to 7, trimmed as in [section 8](#8-menu-import)) | Menu extraction prompt. Ticket prompt. | Catalog save. Ticket photo to order. | A restaurant is imported from screenshots and one of its orders is packed |
| 15–18 | Integration and polish on the demo path only (item 13) | Accuracy numbers for the pitch | Error handling on the demo path | A full run-through works on the device and on the mirrored screen. **Freeze at 18.** |
| 18–24 | Rehearsals and demo mode (item 15) | Re-record the backup video | Pitch | Ten rehearsals, the script clean in nine |

**Go/no-go at hour 2.** Pull about 50 frames from the clips and label them by hand: which product is in the hands, or none. Continue as planned if the model is right on about 9 in 10 and a request takes under about 2 seconds. Otherwise change approach before building more: first the same app with the phone on a stand at chest height, then the end-of-pack check in [section 12](#12-fallbacks). Both numbers are starting thresholds, not measurements.

Record the backup video the first time the script works end to end, and replace it whenever a better run happens.

---

## 4. Who owns what

| Owner | Owns |
|---|---|
| Mobile | The app: camera to frames, `state` to screen and voice. [`docs/mobile-plan.md`](docs/mobile-plan.md). |
| AI | Frame to observation: prompts, schemas, model settings. The clip set and the accuracy numbers. |
| Backend | Observations to events to order state: counting rules, WebSocket, REST, storage. The replay script. |
| Logistics | The mount, real packaging, a rigid paper bag, printed tickets, the backup video, the pitch deck. |

Logistics had no owner in version 1. Name one person now. The packaging is needed in the first hour, because the clips depend on it.

---

## 5. Hardware and props

| Item | Choice |
|---|---|
| Phone | iPhone, rear camera, landscape, screen facing the packer |
| Mount | [REMAX RM-C56 magnetic neck mount](https://www.olx.uz/d/obyavlenie/derzhatel-dlya-semki-ot-pervogo-litsa-pov-remax-rm-c56-ID4hk9o.html), listed at 199,000 UZS |
| Position | Phone 10–15 cm out from the chest, rear camera tilted 35–45° down. Adjust from real footage. |
| Feedback | Voice first, full-screen colour second, vibration only if it can be felt on the mount |
| Bag | Rigid paper bag with an open top, short enough that the camera sees the opening |
| Products | Real packaging for every item in the chosen order and the wrong item. For the example, bring a wrapped cheeseburger, fries carton, nuggets box, apple pie sleeve and bottles of Coca-Cola and Sprite. |
| Network | Phone and backend laptop on the same network. Test the venue Wi-Fi early and keep a phone hotspot ready. |
| Judges' view | AirPlay to a Mac. Fallback: a USB cable and QuickTime Player, New Movie Recording, with the iPhone as the camera. |

```text
              Packer
                 👤
                 │
                 │    ↙ Packer's view of the screen
                 │────╱📱
                 │      ↘
                 │        ↘ Rear camera
                 │          ↘

        ─────────────────────────────
          Ticket     🍔  🍟    🛍️
                 Packing table
```

- The mount is a same-day pickup the seller has not confirmed. Call first, and do not wait for it: record the first clips with the phone held or taped at chest height.
- Before trusting the mount, film a pack with the stock Camera app and check that the view holds when the packer bends and reaches.
- If the neck mount swings too much, use the same app with the phone on a stand at chest height.

---

## 6. Packing recognition

### How it works

1. The phone streams JPEG frames over the WebSocket, as in [`contracts/ws-packing.md`](contracts/ws-packing.md).
2. The backend sends sampled frames to `gpt-6.1-terra`, one frame per request, with one small question.
3. Rules in code turn the answers into events, and events into the order state the phone renders.

The model gets the product names and packaging photos. It never gets the order, so it cannot report what it expects to see.

### The question per frame

The model answers with this structure and nothing else:

```json
{
  "items_in_hands": [9],
  "unknown_item_in_hands": false,
  "hand_over_bag": true,
  "bag_visible": true,
  "view_blocked": false
}
```

`items_in_hands` holds catalog product ids, one entry per physical item, so two cheeseburgers are two entries. Empty hands are an empty list.

### The rules

Every value is a starting point to tune on the clips.

| Rule | Starting value |
|---|---|
| Frames analyzed | 2 per second, sampled from the 4 the phone sends |
| In hand | The same product in 2 analyzed frames in a row |
| Packed (`ADD`) | An in-hand item was last seen over the bag and is then gone from the hands for 2 frames |
| Wrong or extra (`WRONG`, `EXTRA`) | An in-hand item over the bag is not on the order, or its line is already complete. Alert at once, before the drop when possible. The alert clears if the item leaves without being packed. |
| Removed (`REMOVE`) | A packed item is in hand again. Its count goes down by one and its alert clears. |
| Missing (`MISSING`) | Nothing packed for 8 seconds while lines remain. Say what is missing, once per pause. |
| Unknown (`UNKNOWN`) | An item the model cannot match is over the bag for 2 frames. Ask the packer to check. |
| Blocked (`VISIBILITY_GAP`) | The view is blocked or the bag is out of sight for more than 3 seconds during an order. The order does not verify until the packer confirms. |
| Verified | Every line is complete and nothing is unresolved |

Known limits of these rules: an item set down out of the hands near the bag counts as packed, and two identical items grabbed together count once unless the model lists both. If clips show either, the fix belongs in the rules.

Counting and precise spatial judgment are [documented weak spots](https://developers.openai.com/api/docs/guides/images-vision#limitations) of the vision models, which is why they live in code we can replay and debug. Naming a product in a hand is what the model is good at.

### Model settings

| Setting | Starting value | Why |
|---|---|---|
| Model | [`gpt-6.1-terra`](https://developers.openai.com/api/docs/models/gpt-6.1-terra) | Takes images, not video. Its docs name matching product photos to catalog entries as a use. |
| Reasoning effort | `none` | The default is `medium`, which slows every frame |
| Frame detail | `detail: low` | About 170 tokens for a 960×540 frame instead of about 610. Raise it if small items are missed. |
| References | One packaging photo per product at `detail: low`, same order every request | Keeps the start of every request identical |
| Request layout | Instructions and reference photos in the first `developer` message, the frame last | An identical start over 1,024 tokens is read from the prompt cache at 5% of the input price |
| Output | Structured Outputs with the schema above | No parsing code |
| Ordering | Apply answers in frame order (`seq`), whatever order they return in | The rules assume time order |
| If too slow | `service_tier: "fast"` | Twice the price. Measure before relying on it. |

Token figures use the patch rule documented for the GPT-6 family. Its sizing table does not list Terra by name, so read `usage` on the first response to confirm.

Each product adds a reference photo to every request. Measure input tokens per request with the full demo catalog and multiply by 120 at two requests per second to estimate tokens per minute. Cached tokens still count toward the tokens-per-minute limit, so check the key's limit in the first hour.

### Compare once, early

In the first two hours, also run version 1's approach on the same clips: 16 frames per 4-second window, with the model reporting `ADD` and `REMOVE` itself. Keep whichever gets more clips right.

---

## 7. Order source

### P0: order entry in the app

The packer or presenter picks products and quantities from the catalog and starts the order. This is also the fallback whenever a ticket cannot be read.

### P1: the printed ticket beside the bag

- **Not from the frame stream.** From chest height a 960-pixel frame covers about 80 cm of counter, so a 2–3 mm receipt character is about 3 pixels tall. That is an estimate from the geometry, not a measurement.
- **One full-resolution photo instead.** While no order is active, the app sends a full-resolution still. Once the order is matched it switches to streaming. The packer does nothing extra. How the app takes that still is the mobile owner's call.
- **Calibrate the type size.** Even a 12-megapixel still gives only about 12 pixels per character. In the first two hours, print the demo order at 10, 14, 18 and 24 pt, photograph it from chest height, and note the smallest size the model reads correctly. The demo ticket uses that size.
- **No matching code.** The request includes the catalog names and ids, and the model returns a product id and a quantity per line. A line it cannot match comes back empty, and the order falls back to entry in the app.
- **Details.** Send the still with `detail: original`. Keep the ticket upright in the camera's view, because rotated text is a documented weak spot.

---

## 8. Menu import

### Flow

1. Enter the restaurant name.
2. Pick screenshots from the gallery, photograph printed pages, or both. The app re-encodes to JPEG and caps the long edge at about 2,000 px.
3. Upload. The backend sends every image in one request and gets back one deduplicated product list. The app polls until the import is in `REVIEW`.
4. Review: rename, fix a price, remove, add. Save everything in one action.
5. Add packaging photos.

Target for a small menu: from the first screenshot to a saved catalog in under three minutes.

### Extraction rules

- Names stay in the menu's own language: Uzbek, Russian or English.
- Sizes and variants stay separate products: Coca-Cola 0.5 L and 1 L are two.
- A product that appears on overlapping screenshots appears once.
- A field that cannot be read is empty. Nothing is invented.
- Conflicting prices for the same product set `needs_review`.

### Packaging photos

Menu photos do not identify packaged food: a plated cheeseburger looks nothing like a wrapped one. Branded bottles and cans are usually recognized anyway. Everything else needs one photo of the packaged item before the camera can check it, and the review list marks the products still waiting for one.

In the demo the presenter photographs one item live. The rest are done beforehand.

### Later

Cropping product photos out of the menu images is P1. Until it lands, `menu_image_url` and `thumbnail_url` are empty and the app shows placeholders.

---

## 9. App screens

### Packing mode, landscape

```text
┌────────────────────────────────────────────────────┐
│ ORDER #1042        ██░░░░░░░░░░          1/5 ITEMS │
├─────────────────────────┬──────────────────────────┤
│                         │ REMAINING                │
│                         │                          │
│     LIVE CAMERA         │ 🍟 French fries     0/1  │
│                         │    Chicken nuggets  0/1  │
│                         │    +2 more               │
├─────────────────────────┴──────────────────────────┤
│ ✅ Cheeseburger added                              │
└────────────────────────────────────────────────────┘
```

```text
┌────────────────────────────────────────────────────┐
│ ORDER #1042                            ⚠ ALERT     │
├────────────────────────────────────────────────────┤
│                                                    │
│               🔴 WRONG PRODUCT                     │
│                                                    │
│          [Product photo] → [Product photo]         │
│              Sprite          Coca-Cola             │
│                                                    │
│                REMOVE SPRITE                       │
│                                                    │
└────────────────────────────────────────────────────┘
```

```text
┌────────────────────────────────────────────────────┐
│                                                    │
│                        ✅                          │
│                                                    │
│                ORDER VERIFIED                      │
│                                                    │
│                   5/5 ITEMS                        │
│                                                    │
│               READY FOR DELIVERY                   │
│                                                    │
└────────────────────────────────────────────────────┘
```

- Unfinished lines are shown in receipt order. Completed lines drop off. If the rest do not fit, the last row reads "+N more". There is no scrolling.
- Identical products are one line with a counter.
- An alert takes the whole screen until it is resolved.

| Event | Screen | Sound |
|---|---|---|
| Correct item | Green tick | Short beep |
| Wrong or extra item | Red, full screen | Spoken warning |
| Missing item | Orange | Spoken product name |
| Needs a check | Yellow | Spoken request |
| Order verified | Green, full screen | Success sound |

### Merchant mode, portrait

```text
┌────────────────────────────────────┐
│ Your menu is ready                 │
│                                    │
│ 42 products · 6 categories         │
│                                    │
│ BURGERS                            │
│                                    │
│ [📦] Cheeseburger    28,000   ✎    │
│ [ + ] Chicken Burger 32,000   ✎    │
│                                    │
│ DRINKS                             │
│                                    │
│ [📦] Coca-Cola 0.5L   9,000   ✎    │
│                                    │
│ ⚠ 1 product needs a packaging photo│
│                                    │
│ ┌────────────────────────────────┐ │
│ │        Save & start packing    │ │
│ └────────────────────────────────┘ │
└────────────────────────────────────┘
```

Merchant mode also holds the restaurant name, the menu upload and the order entry screen.

---

## 10. Architecture and contracts

```mermaid
flowchart LR
    P[iPhone app] -->|frames over WebSocket| B[Backend]
    B -->|frame and packaging photos| M[gpt-6.1-terra]
    M -->|answer per frame| R[Counting rules]
    R -->|order state| B
    B -->|state, event, alert| P
    P -->|menu images, ticket photo| B
    B --> C[(Catalog)]
```

| Part | Technology |
|---|---|
| Mobile | Flutter, Riverpod, go_router, Dio, `web_socket_channel`, `camera`, `image_picker`, `flutter_tts`, `wakelock_plus` |
| Backend | Python 3.12, FastAPI, Pydantic |
| AI | OpenAI Responses API with `gpt-6.1-terra`. The API key stays on the backend. |
| Storage | The least code that satisfies the contract. No OpenCV in P0. |
| Tests | Clip replay script, pytest for the counting rules, `flutter analyze` and `flutter test` |

### Contracts

- [`contracts/api.md`](contracts/api.md): REST endpoints and JSON shapes
- [`contracts/ws-packing.md`](contracts/ws-packing.md): packing WebSocket messages

Both are **drafts** until mobile and backend sign off in the first two hours. The backend owns the order state: the phone renders what the server sends and never counts on its own.

### Contract changes this plan needs

These are proposals. They take effect through a `[contracts]` PR once both sides agree.

`contracts/api.md`:

- **Add `POST /sessions/{id}/orders`** to start an order by hand. Body: `{"number": "1042", "items": [{"product_id": 3, "quantity": 1}]}`. The new order arrives as a WebSocket `state`.
- **Add `POST /sessions/{id}/receipt`** (multipart, one full-resolution JPEG) to read the ticket. `receipt` messages report progress and a `state` follows a match. P1.
- **Menu imports.** `progress` carries `images_total`, `images_done` and, at the end, `products_found`. `stage` is `ANALYZING`, then `DONE`. There is no `BLURRY` status and no `duplicates_merged`. `/retry` and `POST /menu-imports/{id}/images` are not built in P0.
- **Confirm.** A repeated `/confirm` on an import that is already saved returns the saved products. That gives the idempotency the app relies on without storing keys.
- **Photos.** `menu_image_url`, `thumbnail_url` and an import item's `image_url` are empty until photo cropping lands.
- **Order history.** `GET /orders` and `GET /orders/{id}` are P1.

`contracts/ws-packing.md` keeps its shape:

- `order` stays `null` until an order is started by hand or a ticket is matched.
- `BAG_CLOSING` is not sent in P0. The missing-item reminder arrives as an `alert` of kind `MISSING`.
- For a `WRONG` item, `expected_product_id` is the unfinished line in the same category, or empty.
- The phone keeps sending about 4 frames a second. The backend decides how many to analyze.

---

## 11. Tests and targets

### The clip set

Recorded in the first two hours and extended every time a live run fails. Each clip is stored with the events it should produce. Small clips go in `fixtures/footage/`; larger ones go on the shared drive with a link there.

| # | Clip | Expected |
|---|---|---|
| 1 | Correct order, five distinct products | Five adds, verified only after the fifth |
| 2 | Wrong drink moved to the bag, then withdrawn | Alert, then cleared. Nothing packed. |
| 3 | Wrong drink dropped in, then taken out | Alert, add, remove, cleared |
| 4 | Fries forgotten, packer pauses | Missing reminder for fries |
| 5 | An item carried across the bag without going in | Nothing packed |
| 6 | Hands or body block the view for a few seconds | Visibility gap, no verification |
| 7 | A second Coca-Cola goes in | Extra alert |
| 8 | P1: two cheeseburgers, one after the other | Two adds |
| 9 | P1: one item in each hand | Two adds |

The replay script runs every clip through the same code path as the WebSocket. It prints the events produced against the events expected, the number of clips passing and the median request time. Run it after every prompt or rule change.

The counting rules also get unit tests on scripted answers, with no API calls.

### Targets

| Measure | Target |
|---|---|
| Demo script, clean runs in rehearsal | 9 of 10 |
| P0 clips passing | All seven |
| Orders verified with a wrong or missing item, across the clips | 0 |
| Time from item over the bag to spoken alert | Under 5 seconds. Measure at hour 2. |
| Menu import, products found on the demo screenshots | At least 90% |
| Ticket read at the calibrated type size | Correct on every prepared ticket |

These are targets to check, not results. The measured clip results go in the pitch.

---

## 12. Fallbacks

| Problem | Fallback |
|---|---|
| The mount is late or swings too much | The same app with the phone on a stand at chest height |
| Recognition fails the hour-2 check | The stand first. Then the end-of-pack check below. |
| The live loop is too slow | Fewer frames per second, smaller frames, Fast mode. Then the end-of-pack check. |
| A recognition is missed during the live demo | Finish, confirm the item by hand, carry on |
| The ticket cannot be read | Order entry in the app |
| Menu import is not ready or fails on stage | Pre-loaded catalog, said openly |
| Venue Wi-Fi blocks phone-to-laptop traffic | A phone hotspot for both |
| AirPlay fails | USB cable and QuickTime Player, New Movie Recording, with the iPhone as the camera |
| Live recognition is unreliable at the venue | Replay recorded frames through the same pipeline (`FrameSource` in the mobile plan), labeled as recorded |
| Internet or the API is down | The backup video, labeled as recorded |

**End-of-pack check.** Record the pack and send the whole clip to GPT-6.3 Astra with the [`video_read` tool](https://developers.openai.com/api/docs/guides/tools-video-understanding) when the packer finishes. Mistakes are still caught before handoff, without the instant alert. The tool was added this month, only Astra supports it, and we have not tested it.

---

## 13. Pitch

**PackCheck turns a restaurant's existing menu and an ordinary smartphone into a delivery quality check.**

- No POS integration.
- No cameras to install.
- No model training.
- Setup from the menu the restaurant already has.
- The packer does not touch the phone or change how they pack.

Say these plainly, because the judges will ask:

- **Packaging photos.** Each unbranded item needs one photo of its packaging, about ten seconds each.
- **Identical wrappers.** Two burgers in the same wrapper cannot be told apart by any camera. They need a sticker or a marked wrapper.
- **Numbers.** Report the clip results as measured: how many seeded mistakes were caught and how many false alarms there were.

---

## 14. Repository layout and how we work

| Path | Owner | What |
|---|---|---|
| `apps/mobile/` | Mobile | Flutter iPhone app: merchant onboarding (portrait) and packing mode (landscape) |
| `apps/backend/` | Backend + AI | FastAPI service, SQLite, menu, receipt and packing recognition |
| `contracts/` | Everyone | REST and WebSocket contracts. The single source of truth between mobile and backend |
| `fixtures/` | Everyone | Sample menus, receipts and short recorded footage for tests and the demo |
| `docs/` | Everyone | Plans and notes |

- **One feature per PR into `main`.** Keep PRs small and merge them fast.
- Branch names: `mobile/<nn>-<feature>`, `backend/<feature>`, `ai/<feature>`.
- PR title prefix: `[mobile]`, `[backend]`, `[ai]` or `[contracts]`.
- **Contract changes go first.** If an endpoint or message shape changes, update `contracts/` in its own PR (or the same PR) and tag the other side for review.
- `main` must always build. Each app gets its own CI workflow, filtered to its own folder.

---

## 15. What changed from version 1

Version 1 was `PackCheck-Hackathon-Plan.md`. This README replaces it.

- **Order of work.** Packing recognition comes first and menu import after it. Version 1 spent the first six hours on import and reached a live wrong-item alert at hour 15.
- **Demo.** The presenter chooses the order from the full catalog. The script works with different order sizes and still demonstrates a wrong item and a missing item.
- **Recognition.** One question per frame with counting in code, instead of the model counting events across 16-frame windows.
- **Order source.** Order entry in the app first. The ticket is read from a full-resolution photo, because it is unreadable in the frame stream.
- **Packaging photos.** Required for unbranded items instead of optional.
- **Menu import.** One model request. No preprocessing, staged progress, blur detection or retry.
- **Fallbacks.** A stand for the phone, an end-of-pack check, and a cable for screen mirroring.
- **Logistics.** Now has an owner.
- **Unchanged.** The wearable iPhone and neck mount, Flutter, FastAPI, `gpt-6.1-terra`, the WebSocket transport, and the rule that the backend owns the order state.

What this asks of each owner:

- **Mobile.** Build items 8 to 12 before items 3 to 7. Trim item 5 (no retry or stage counters) and item 10 (lines and "+N more" only). Add the order entry screen. The fake WebSocket replays the selected order. `docs/mobile-plan.md` still follows the version 1 schedule.
- **Backend and AI.** Start with the clip set and the per-frame check, then the counting rules. Menu import waits until the demo script passes.
- **Contracts.** Apply the list in [section 10](#10-architecture-and-contracts) once both sides agree.
