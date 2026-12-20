# PackCheck

PackCheck reads a printed restaurant order and helps the packer check each item before handoff. A merchant can import a menu from screenshots or photos and save packaging photos alongside the catalog.

**The [mobile app](apps/mobile/README.md) runs offline.** Receipt scans, menu imports, live label hints and replay photos use native text recognition. Packing also compares packages with local catalog photos. The packer taps a checklist row or a visual suggestion for each unit packed. The phone stores the catalog and order history locally. No credentials or backend deployment are required.

This document includes the original 24-hour goals, scripted automatic packing rules and historical benchmarks. The running app cannot detect hands or bag movements from text. See the [mobile plan](docs/mobile-plan.md#3-packing-session-and-local-ocr) for the current behavior.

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
14. [Tashkent business plan](#14-tashkent-business-plan)
15. [Repository layout and how we work](#15-repository-layout-and-how-we-work)
16. [Roadmap](#16-roadmap)

---

## 1. The demo we are building toward

This hands-free flow is a target for future on-device recognition. Today the packer confirms each unit. The printed receipt can include catalog products and clearly printed items missing from the catalog. Neither the catalog nor the order has a fixed item limit.

**Example order #1042** includes a cheeseburger, French fries, chicken nuggets, apple pie and Coca-Cola, one of each. A Sprite from the same catalog sits on the counter as the wrong item.

| Step | The packer | The app |
|---|---|---|
| 1 | Places the printed receipt beside the empty bag | Reads the receipt, shows the checklist and says "Order 1042. Five items. Start packing." |
| 2 | Puts the cheeseburger in the bag | Ticks it, short beep |
| 3 | Moves the Sprite toward the bag | Red screen, says "Sprite is not on this order" |
| 4 | Puts the Sprite back, or takes it out of the bag | Clears the alert |
| 5 | Packs the nuggets, apple pie and Coca-Cola one at a time | Ticks each item and reaches 4/5 |
| 6 | Pauses as if finished | After a few seconds says "French fries still missing" |
| 7 | Puts the fries in | Shows 5/5 and green "Order verified" |
| 8 | Takes the bag and receipt away | Waits for the next receipt in the same session |

For a different receipt, use a catalog product outside the order for the wrong-item alert and leave one ordered item until after the pause. A clean run goes from receipt to verification without touching the phone. The target is 9 clean runs in 10 rehearsals with the full demo catalog.

**Off-catalog rehearsal #1044.** Replace Coca-Cola with Fanta Orange 0.5 L and leave Fanta out of the catalog. The checklist still starts at 0/5. Pack the bottle with the label visible for the [local label check](#off-catalog-items-p0). Repeat with a fresh order number and the size covered. The app should ask the packer to check the size before verifying.

The pitch has three parts:

1. **Set up a restaurant** from delivery-app screenshots, in under a minute. If menu import is not ready by the freeze, we enter the products by hand in advance and say so.
2. **Pack an order** with the script above.
3. **Why it matters**, in [section 13](#13-pitch).

---

## 2. Scope

### Current packing flow

1. Placing a receipt starts one order hands-free. Ambiguous receipts require another photo or manual order entry.
2. The phone checks visible labels against the catalog and any off-catalog items on the order. A match is a hint only.
3. Tap an unfinished row to confirm one packed unit. The Dart engine updates the checklist, reminds the packer of missing products and verifies the order when all counts and checks are complete.
4. **Finish** opens a review of remaining items. Manual checks stay available if the camera or OCR fails.
5. Replay uses the same label reader with a separate in-memory order.

The local catalog starts empty. In **Restaurant & menu**, add each product with a name and a packaging photo. Save the catalog to make the products available for receipt matching, manual entry and recognition.

### P1: in this order, after the P0 script runs clean

1. Menu import from screenshots and photos, review, save (items 3 to 6).
2. Packaging photos taken in the app (item 7).
3. Recognize two or more units of the same product in one order.
4. Product photos cropped out of the menu images.
5. End-of-pack check of the whole clip on the device.
6. Order history (item 14).
7. After packer confirmation, suggest the receipt name, variant and a packaging frame for merchant review. Only merchant approval adds a product to the catalog.

### Cut or shrunk

| Earlier plan | v0 |
|---|---|
| FastAPI, WebSockets, server database and session synchronization | All scanning, packing decisions and durable app state stay on the phone. |
| Menu page uploads | Local OCR reads one page at a time. Dart merges drafts by name and variant. |
| Automatic pickup and removal detection | Confirm each unit manually. The automatic rules remain covered by scripted tests ([section 6](#6-packing-recognition)). |
| Receipt read from the video stream | One full-resolution receipt photo starts the order. Manual entry is the fallback ([section 7](#7-order-source)). |
| 12 tables, order history, aliases | Local SQLite for the catalog, current session and receipt deduplication. No history screen in P0. |
| Three checklist layouts for large orders | Unfinished lines in receipt order, then "+N more". |

---

## 3. Schedule

"Items" are the numbered rows in [`docs/mobile-plan.md`](docs/mobile-plan.md).

| Hours | Mobile UI and camera | On-device recognition | Dart engine and storage | Done when |
|---|---|---|---|---|
| 0–2 | Test capture, frame sampling and a spoken alert (items 1, 2). Record chest-height clips. | Check local OCR on the phone. | Add rehearsal products and prepare scripted inputs. | The demo receipt is legible from the mount |
| 2–5 | Automatic receipt capture, spoken start, label hints and checklist (items 8, 9, 10) | Separate off-catalog lines from ambiguous reads. | Validate receipts, prevent duplicate starts and persist the session. | A printed receipt starts the order and tapping a row credits one unit |
| 5–11 | Rescan, manual entry, alerts, line confirmation, verification and reset (items 8, 11, 12) | Test labels with different sizes and save failures for replay. | Handle corrections, idle reminders, recovery and reset. | Both outcomes of #1044 rehearsed |
| 11–15 | Restaurant setup, menu batch, review, packaging photos (items 3 to 7) | Check menu rows and prices. | Save reviewed catalog and photo references locally. | A receipt starts an order against the imported catalog |
| 15–18 | Integration and polish on the demo path only (item 13) | Accuracy numbers for the pitch | Test interruption and restart on the phone | Run on the phone alone, then mirror the screen. **Freeze at 18.** |
| 18–24 | Rehearsals and demo mode (item 15) | Report measured accuracy and alert times | Replay any failures and check counts | Ten rehearsals, nine clean runs and a backup video ready with logistics |

Record the backup video the first time the script works end to end, and replace it whenever a better run happens.

---

## 4. Who owns what

| Owner | Owns |
|---|---|
| Mobile UI and camera | Capture, frame sampling, manual entry, screens and native iOS speech. [Mobile plan](docs/mobile-plan.md). |
| On-device recognition | Integrate native text recognition, label clips and measure accuracy and latency. |
| Dart engine and storage | Own the Riverpod session, pure Dart counting and verification, SQLite recovery, local catalog and replay tests inside the Flutter project. |
| Logistics | The mount, real packaging, a rigid paper bag, printed tickets, the backup video, the pitch deck. |

Assign logistics before recording. The clips depend on real packaging in the first hour.

---

## 5. Hardware and props

| Item | Choice |
|---|---|
| Phone | iPhone, rear camera, landscape on the mount (portrait also works), screen facing the packer |
| Mount | [REMAX RM-C56 magnetic neck mount](https://www.olx.uz/d/obyavlenie/derzhatel-dlya-semki-ot-pervogo-litsa-pov-remax-rm-c56-ID4hk9o.html), listed at 199,000 UZS |
| Position | Phone 10–15 cm out from the chest, rear camera tilted 35–45° down. Adjust from real footage. |
| Feedback | Voice first, full-screen colour second, vibration only if it can be felt on the mount |
| Bag | Rigid paper bag with an open top, short enough that the camera sees the opening |
| Products | Real packaging for every item in the chosen order and the wrong item. Bring a wrapped cheeseburger, fries carton, nuggets box, apple pie sleeve, Coca-Cola, Sprite and a 0.5 L Fanta Orange for #1044. |
| Network | Rehearse scanning and packing in airplane mode. |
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

1. During packing the phone samples small color and edge maps up to ten times per second. It compares several regions and scales with the whole photo catalog. Two recent matches with a clear lead can show a tappable suggestion, even for a hidden row. See the [video regression](apps/mobile/README.md#replay-the-six-package-regression).
2. The phone also reads up to two JPEGs per second from the camera. Replay uses selected photos in order. Only one label read runs at a time.
3. The phone looks for the same product in two consecutive frames. A partial name like “fries” can identify “French fries” if only one product fits. Extra text around the name is fine. The phone can show a label match, a warning for a catalog product outside the order, or a reminder that a line is already complete.
4. Packaging and text can be visible on the counter. Only packer confirmation changes counts. A failed scan or disappearing label never counts as a drop.

### Off-catalog items (P0)

Keep the printed name and size on the checklist. The label reader compares normalized units so “Fanta Orange 500 ml” can match “Fanta Orange 0.5 L”. Different flavors or ambiguous labels produce no match. Check the packaging and tap the correct row. Use **Finish** to review anything outstanding.

### The rules

The engine also supports the following **scripted** observations for testing future automatic recognition. The live scanner supplies text hints only. Timers, confirmations and verification run in the live app.

| Rule | Starting value |
|---|---|
| Frames analyzed | 2 per second, sampled locally from 4 captured per second |
| In hand | The same product in 2 analyzed frames in a row |
| Packed (`ADD`) | An in-hand item was last seen over the bag and is then gone from the hands for 2 frames |
| Wrong or extra (`WRONG`, `EXTRA`) | An in-hand item over the bag is not on the order, or its line is already complete. Alert at once, before the drop when possible. The alert clears if the item leaves without being packed. |
| Removed (`REMOVE`) | A packed item is in hand again. Its count goes down by one and its alert clears. |
| Missing (`MISSING`) | Nothing packed for 8 seconds while lines remain. Say what is missing, once per pause. |
| Unknown (`UNKNOWN`) | An unidentified item is over the bag for 2 frames. Ask the packer to check unless the second pass can resolve it within the deadline. |
| Blocked (`VISIBILITY_GAP`) | The view is blocked or the bag is out of sight for more than 3 seconds during an order. The order does not verify until the packer confirms. |
| Verified | Every line is complete and nothing is unresolved |

Known limits of these rules: an item set down out of the hands near the bag counts as packed, and two identical items grabbed together count once unless the model lists both. If clips show either, the fix belongs in the rules.

### Packing latency benchmark

**Historical cloud experiment.** The current scanner has no remote inference path. The following measurements describe the earlier prototype.

On 19 December 2026 we sent 480 timed frames to the live Terra API on one Mac. Each setting had two 30-second runs at 2 frames per second, with five simulated drops per run. We reversed the order of the settings for the second round. The 960×540 camera frames stayed the same. Switching the six synthetic references from 960×540 to 512×288 on a plain background reduced the average request from 743 KB to 136 KB.

| Tier | References | API median | API p95 | Median item confirmation | Slowest confirmation | Cost per bag |
|---|---|---:|---:|---:|---:|---:|
| Standard | Original | 2.04 s | 5.86 s | 4.95 s | 12.90 s | $0.0453 |
| Fast | Original | 1.42 s | 3.09 s | 2.38 s | 7.61 s | $0.0906 |
| **Standard** | **Compact** | **1.75 s** | **2.76 s** | **2.58 s** | **3.49 s** | **$0.0453** |
| Fast | Compact | 1.63 s | 2.76 s | 2.28 s | 3.15 s | $0.0906 |

API times measure the round trip for each frame. Item times run from a simulated drop halfway between samples to the second empty-hand result in sequence. That takes 0.75 seconds of sampling plus the time to receive that result and any earlier frames still pending. One 12.65-second request delayed several later results.

Only 88 of 120 compact Standard requests finished within two seconds. The Mac simulation excluded phone capture, audio and off-catalog checks.

The [request log](docs/benchmarks/terra-2026-12-19.csv) covers the 480 frames, four warmups, two receipt scans and one connectivity test. Estimated spend was $0.39 in total. To reproduce the table, group `stream` rows by tier and references. Use `http_s` for API times and add 0.75 seconds to `ordered_lag_s` at frames 10, 22, 34, 46 and 58 of each run for item times. Each bag includes 60 frames and one receipt at the same tier.

### Expected API cost per bag

These historical costs inform the [business scenarios](#14-tashkent-business-plan). The current app incurs no per-image API fees. The earlier 30-second estimate rounded up to $0.05 per bag.

| Packing time | Frames analyzed | Estimated cost including receipt |
|---|---:|---:|
| 15 seconds | 30 | $0.032 |
| 30 seconds | 60 | $0.045 |
| 60 seconds | 120 | $0.072 |

The calculations used the benchmark token counts and historical rates per million tokens ($1 input, $0.05 cached input, $1.25 for 30-minute cache writes and $5 output).

- Add one 12 MP receipt scan per bag. The single Standard scan took 4.01 seconds and cost $0.0186.
- Add $0.000445 per frame on average. All 480 timed frames reused 1,221 cached tokens after warmup, with 181 new input tokens and 40–41 output tokens each.
- A 30-second, five-item bag averages about $0.009 per item including the receipt. A cold start adds about $0.0015 for the first cache write.

With caching disabled for all requests, the same token counts would cost about $0.11 per 30-second bag. That estimate excluded larger catalogs, retries, off-catalog checks and menu import.

### On-device catalog matching

**Post-demo trial for v2.** Start with one clear photo of the actual package per product variant. During onboarding, generate 20 additional views of each photo by changing rotation, framing, zoom, perspective, lighting and blur. Use MobileCLIP-S0 to encode each view, including the original, as a vector of numbers (an embedding). Store the 21 embeddings on the phone.

During packing, encode each held item once per analyzed frame. Search the merchant's **entire catalog** so an unexpected Sprite can still surface on a Coca-Cola order. Rank each product by its closest view and keep the top three distinct products. In the [post-demo trial](docs/mobile-plan.md#7-on-device-catalog-matching), compare the results with labeled clips. Local predictions cannot tick a line, clear an alert or verify an order.

#### Catalog augmentation benchmark

On 19 December 2026 we tested 781 held-out grocery photos across 31 products on an Apple M5 Pro Mac. Each row compares the same source photos before and after adding 20 views per photo. **Top 1** means the first choice was correct. **Top 3** means the correct product appeared anywhere in the shortlist.

| Source photos per product | Top 1, original → augmented | Top 3, original → augmented |
|---|---:|---:|
| 1 in-store photo | 64.5% → 72.5% | 92.3% → 96.3% |
| 3 in-store photos | 69.3% → 77.0% | 95.8% → 97.8% |
| 5 in-store photos | 78.1% → 81.4% | 95.9% → 97.4% |
| 1 clean catalog photo | 86.0% → 91.2% | 97.3% → 99.4% |

With five in-store photos, shortlist misses fell from 32 to 20. Before augmentation, one clean catalog photo outperformed five in-store photos. With all 20 variations of that clean photo, the right product appeared in 776 of 781 shortlists, but only 712 first choices were correct. Nine of the 16 recovered misses were Oatly oat milk.

Every test item had a catalog entry. When we restricted the catalog to six products, the matcher falsely accepted 22 of 612 unfamiliar items with the same 20 variations. These are still-image results. Phone speed, wearable recognition and order verification remain untested. See the [model comparison, test methods and results](docs/benchmarks/packaging-2026-12-19.md).

---

## 7. Order source

### P0 starts with the printed receipt

1. **Place the receipt.** With no active order, the phone shows "Scan receipt". When the receipt is steady, the phone captures one full-resolution JPEG and waits for the read to finish before taking another.
2. **Read the whole order.** Run [on-device text recognition](apps/mobile/README.md#on-device-receipts) on the photo. Match the order number and item rows locally. Include a printed footer, preferably the total unit count. Distinguish unique catalog matches, clear off-catalog items, ambiguous matches and cropped or unreadable text.
3. **Start packing.** The Dart engine requires an order number, at least one item and positive whole quantities. Keep each clear off-catalog item on this order only with `product_id: null`. Once every line is accounted for, save the order and its number together in SQLite. Start label reading and announce the order number and total quantity once, including off-catalog items.
4. **Wait for the next receipt.** After verification the phone stops reading labels, clears the active order and waits for the old receipt to leave view. Keep used numbers for the session so retries, app restarts and repeat scans cannot start the same number twice.

### If the receipt is incomplete or ambiguous

Keep the order empty. Never skip an uncertain line or guess a variant. For example, “Cola” with two possible catalog sizes needs clarification. Ask the packer to reposition the receipt for another photo. If the entire order is available in the catalog, the packer can also enter it by hand. The same duplicate checks apply.

### Check legibility in the first two hours

At chest height a 960-pixel packing frame covers about 80 cm of counter, leaving roughly 3 pixels per 2–3 mm character. That estimate is why the app takes a separate still. Print the demo order at 10, 14, 18 and 24 pt, photograph each from the mount and use the smallest size that reliably gives the correct number and every line.

---

## 8. Menu import

### Flow

1. Open **Restaurant & menu**. The restaurant name is optional.
2. Pick screenshots from the gallery, photograph printed pages, or both. The app re-encodes to JPEG and caps the long edge at about 2,000 px.
3. Tap **Read on device**. The phone reads the pages one at a time and merges matching products. Keep the selected images available for retry if a page fails.
4. Rename, correct prices, remove or add products. Save the reviewed catalog in one SQLite transaction.
5. Store new packaging photos on the phone and link them to their product variants.

Target for a small menu: from the first screenshot to a saved catalog in under three minutes.

### Extraction rules

- Use one product per row with an optional size and trailing price. The bundled Android reader supports Latin script.
- Sizes and variants stay separate. Matching names and variants across pages merge into one draft.
- Review every draft, remove headings and check conflicting prices before saving.

### Packaging photos

Menu photos do not identify packaged food. A plated cheeseburger looks nothing like a wrapped one. Collect one packaging photo per unbranded catalog item and flag any missing photos for review. A clearly labeled bottle can also be checked without a reference via the off-catalog flow. An unmarked wrapper requires a packer check.

For [local matching](#on-device-catalog-matching), photograph each variant against a plain background with the name, size and flavor visible. Retake a photo if glare or fingers hide the distinguishing mark. Keep the original for the catalog. Keep the extra views on the device.

In the demo the presenter photographs one item live. The rest are done beforehand.

### Later

Cropping product photos out of the menu images is P1. Until then the app shows placeholders for missing menu photos.

---

## 9. App screens

### Packing mode, landscape

These are design targets. The current app shows label hints and requires confirmation by tapping an item or using **Finish**.

Packing also turns to portrait. The camera sits above the remaining list, and alerts show the picture above the words.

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
- Identical products are one line with a counter. Show the printed name and variant for off-catalog items.
- An alert takes the whole screen until it is resolved.

| Event | Screen | Sound |
|---|---|---|
| Waiting for an order | Place receipt beside bag | — |
| Reading receipt | Reading receipt… | — |
| New order | Order number and checklist | "Order 1042. Five items. Start packing." |
| Incomplete or ambiguous receipt | Reposition receipt, with manual entry available | Spoken request to reposition |
| Previously packed receipt | Waiting for next receipt | — |
| Correct item | Green tick | Short beep and the product name, e.g. "Coca-Cola, 2 of 3". Turn off with **Say item names** on the home screen or the speaker button while packing. Never interrupts a warning. |
| Wrong or extra item | Red, full screen | Spoken warning |
| Missing item | Orange | Spoken product name |
| Needs a check | Yellow | Spoken request |
| Unidentified package | Yellow, choose a line or “Nothing added” | “Which item did you pack?” |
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

Merchant mode also holds the restaurant name and menu import. Save the catalog and select **Start packing** to open the receipt scanner. Manual order entry is available from the failed scan screen.

---

## 10. Architecture and contracts

The phone owns the packing session. The camera and photo picker feed a single [on-device OCR channel](apps/mobile/lib/features/vision/data/local_ocr.dart). Dart validates receipts, prepares menu drafts and displays label hints. Packaging photos are stored as local files for the checklist and [visual matcher](apps/mobile/lib/features/packing/data/package_matcher.dart).

```mermaid
flowchart LR
    Camera[Camera and photo picker] --> OCR[Apple Vision or bundled ML Kit]
    OCR -->|Receipt rows| Parser[Receipt validation]
    OCR -->|Menu rows| Review[Merchant review]
    OCR -->|Live or replay text| Hints[Label hints]
    Catalog[Local catalog] --> Parser
    Camera --> Match[Visual matcher]
    Catalog --> Match --> Hints
    Catalog --> Hints
    Review -->|Save| Catalog
    Parser --> Engine[Pure Dart packing engine]
    Engine --> Session[Riverpod session]
    Session -->|Packer confirmations| Engine
    Session <--> DB[(Local SQLite)]
    Catalog <--> DB
    Session --> UI[Checklist, alerts and speech]
    Hints --> UI
```

The [REST](contracts/api.md) and [WebSocket](contracts/ws-packing.md) drafts describe an archived server design. See the [mobile session flow](docs/mobile-plan.md#3-packing-session-and-local-ocr) for the current implementation.

---

## 11. Tests and targets

### P0 receipt checks

Use photos in `fixtures/receipts/` and rehearse on the mount. Print a different order number for each run in the same session.

| Scenario | Expected result |
|---|---|
| Place receipt #1042 beside the bag | One announcement, all five lines in the order at 0/5 and live packing frames without a tap |
| Read #1044 with Fanta absent from the catalog | All five items at 0/5, no catalog change |
| Read two off-catalog sizes and restart the app | Distinct stable line IDs, quantities and variants preserved. Confirming one leaves the other outstanding. |
| Obscure the order number, crop a line or use an ambiguous variant | No order or packing frames. Repositioning triggers a fresh read. Manual fallback starts the complete order if needed. |
| Retry a read or resume during packing | Same order and counts, no second announcement |
| Leave #1042 in view after verification, then present it again | No second order |
| Replace it with #1043 | A new checklist with zero packed items in the same session |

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
| 8 | Pack Fanta Orange 0.5 L with its label visible on #1044 | One second pass and one add after the drop |
| 9 | Cover the size or show an unmarked wrapper | Ask for confirmation, no automatic credit or verification |
| 10 | Offer Fanta 1 L for the 0.5 L line, then withdraw it | Flag the mismatch, no credit for the wrong size |
| 11 | Offer catalog Sprite on #1044 | Immediate wrong-item warning, no second pass |
| 12 | P1: two cheeseburgers, one after the other | Two adds |
| 13 | P1: one item in each hand | Two adds |

Use scripted observations for automatic packing rules, including late results, corrections and duplicate confirmations. Use real JPEGs for OCR and replay tests. Check that visible or disappearing labels never change counts. Interrupt a read and relaunch the app. Confirm that the saved order, pending checks and packed quantities survive.

### Targets

| Measure | Target |
|---|---|
| Demo script, clean runs in rehearsal | 9 of 10 |
| P0 clips passing | All eleven |
| Orders verified with a wrong or missing item, across the clips | 0 |
| Time from item over the bag to spoken alert | Under 5 seconds. Estimate at hour 2 and verify during live rehearsals. |
| Menu import, products found on the demo screenshots | At least 90% |
| Readable receipts at the calibrated type size | Correct order number, products, variants and quantities on every prepared receipt |
| Partial or duplicate orders started in receipt checks | 0 |

These are targets to check, not results. The measured clip results go in the pitch.

---

## 12. Fallbacks

| Problem | Fallback |
|---|---|
| The mount is late or swings too much | The same app with the phone on a stand at chest height |
| Labels are unreadable or the camera stops | Check packaging by hand. Tap each row or use Finish to confirm the remaining items. |
| The receipt is unreadable or ambiguous | Reposition and rescan. Manual entry is available for a complete catalog order. |
| A clearly printed product is absent from the catalog | Keep it on the checklist and ask the packer to confirm it. |
| Menu import fails | Retake the unreadable page or enter products manually. |
| AirPlay fails | USB cable and QuickTime Player, New Movie Recording, with the iPhone as the camera |
| Live label recognition is unreliable at the venue | Replay selected photos through the same local OCR, labeled as recorded. |

---

## 13. Pitch

**PackCheck turns a restaurant's existing menu and an ordinary smartphone into a delivery quality check.**

- No POS integration.
- No cameras to install.
- No model training.
- Setup from the menu the restaurant already has.
- The packer places the receipt beside the bag and taps each item as it goes in. Manual entry is available if the receipt cannot be read.
- A missing catalog entry stays on the checklist. The app can match a visible package label to its printed name and size.

Say these plainly, because the judges will ask:

- **Packaging photos.** Each unbranded item needs one photo of its packaging, about ten seconds each.
- **Identical wrappers.** Two burgers in the same wrapper cannot be told apart by any camera. They need a sticker or a marked wrapper.
- **Numbers.** Report the clip results as measured: how many seeded mistakes were caught and how many false alarms there were.

---

## 14. Tashkent business plan

**Start with fast-food chains in Tashkent.** A missing drink can cost a restaurant a refund or a second delivery. Test whether catching mistakes before handoff saves enough to pay for PackCheck. Chains can reuse packaging photos and training across branches.

[Tashkent reported 5,678 catering enterprises](https://toshstat.uz/2026/savdo/savdo2.pdf#page=3) on 1 March 2026. The number of eligible branches is unknown. Look for high delivery volume, readable tickets and distinguishable packaging. [EVOS](https://evos.uz/ru/branches), [Les Ailes](https://lesailes.uz/en/tashkent/branch) and [Oqtepa Lavash](https://oqtepalavash.uz/en/filial) are prospects. No pilot partner is confirmed.

**Test 1,200 UZS per cloud check** on orders with frequent or costly mistakes. If on-device recognition proves reliable and affordable, offer **390,000 UZS per branch per month**. At 100 paying branches that would mean **468 million UZS in annual recurring revenue (ARR)**. Prices, adoption, error rates and future costs are assumptions to validate.

| First 90 days | Goal |
|---|---|
| Days 1–30 | Interview 15 operators, collect error rates and costs, and recruit two branches. |
| Days 31–60 | Supervise 2,000 comparable orders. At each branch, compare 500 packed as usual with 500 assisted by PackCheck. |
| Days 61–90 | Review savings and packing times with managers, test both prices and win one paying branch. |

Keep the private v0 demo on the team's iPhone. Validate live recognition and review privacy before testing real orders. The cloud pricing scenarios below use historical benchmarks. The current app runs offline.

<details>
<summary>Who to sell to first</summary>

| Priority | Buyer | Reason |
|---|---|---|
| First | Fast-food chain operations leads | Standard packaging and repeatable rollout across branches. |
| Second | Independent restaurants and dark kitchens | Easier access to owners, usually smaller contracts. |
| Later | Delivery platforms | Broad merchant reach, longer sales cycles. |

</details>

<details>
<summary>Branch economics and revenue at 10, 50 and 100 branches</summary>

| Per branch per month | Cloud checks | Future on-device subscription |
|---|---:|---:|
| Price | 1,200 UZS/check | 390,000 UZS/month |
| Checks | 500 selected orders | 3,000 orders |
| Revenue | 600,000 UZS | 390,000 UZS |
| Recognition per check | ~610 UZS | Target ≤35 UZS |
| Recognition spend | 305,000 UZS | 105,000 UZS at target |
| Support allowance | 50,000 UZS | 50,000 UZS |
| Gross profit after recognition and support | 245,000 UZS | 235,000 UZS |
| Gross margin | 41% | 60% |

One check covers one bag. The [30-second demo estimate](#expected-api-cost-per-bag) of $0.05 converts to about 610 UZS at [12,168.34 UZS/USD on 18 December 2026](https://cbu.uz/uz/arkhiv-kursov-valyut/json/USD/2026-12-18/). The receipt scan alone cost $0.0186 (~226 UZS). Measure the operating costs of local recognition against the 35 UZS target. [Delever's kitchen display module](https://delever.io/pricing) lists at 390,000 UZS/month, a local price reference for a different product.

**Revenue and gross profit in millions of UZS** at the volumes above.

| Paying branches | Cloud revenue/month | Cloud gross profit/month | Subscription revenue/month | Subscription gross profit/month | Subscription ARR |
|---:|---:|---:|---:|---:|---:|
| 10 | 6 | 2.45 | 3.9 | 2.35 | 46.8 |
| 50 | 30 | 12.25 | 19.5 | 11.75 | 234 |
| 100 | 60 | 24.5 | 39 | 23.5 | 468 |

Each scenario assumes every branch uses the same model. ARR equals monthly subscription revenue × 12. Cloud revenue varies with usage. Gross profit excludes overhead and customer acquisition.

</details>

<details>
<summary>How many mistakes must a branch prevent?</summary>

Assume each prevented error saves **50,000 UZS** in merchant-paid refunds, replacements and redelivery. Divide the monthly fee by savings per error and round up. For expansion, multiply the fee by 1.5 before rounding.

| Monthly threshold | Cloud (500 checks) | Subscription (3,000 checks) |
|---|---:|---:|
| Cover the fee | 12 errors | 8 errors |
| Save at least 1.5× the fee | 18 errors | 12 errors |
| Required drop in error rate for expansion | 3.6 percentage points | 0.4 percentage points |

At this assumed loss, a branch with fewer than 18 mistakes per 500 selected orders cannot reach the cloud savings target even with perfect detection.

Compare similar baskets and shifts within each branch. Multiply the drop in actual losses per order by monthly eligible orders and deduct extra labor. Count each loss once. Track false alarms and median packing time. If the sample is inconclusive, extend the trial before expanding.

</details>

<details>
<summary>Three illustrative 90-day cash budgets</summary>

Each option covers 1,000 assisted checks at 610 UZS and a 200,000 UZS [mount allowance](#5-hardware-and-props). Baseline orders use no API calls. Assume no pilot revenue.

| Scenario | Checks + mount | Travel, supplies and contingency | Phone and pay | Total UZS |
|---|---:|---:|---:|---:|
| Founder-funded | 810,000 | 1,190,000 | Existing phone, unpaid founders | 2,000,000 |
| Salaried team | 810,000 | 1,190,000 | 8,000,000 phone + 2 people × 15,000,000 × 3 months | 100,000,000 |
| Capped experiment | 810,000 | 690,000 | Existing phone, unpaid founders | 1,500,000 |

These are planning allowances. Track founder hours separately. Under the cap, stop new checks before exceeding the budget and report the actual sample size.

</details>

**Expand only if** measured merchant savings reach 1.5× the fee, packing stays within the branch's agreed time limit and gross profit per branch is positive. Repeat across Tashkent, then other Uzbek cities, then Central Asia.

---

## 15. Repository layout and how we work

| Path | Owner | What |
|---|---|---|
| `apps/mobile/` | Mobile, AI and engine | Flutter screens, camera, native OCR, Dart rules, local data and tests |
| `apps/backend/` | Future v1 work | No service required for scanning or packing. |
| `contracts/` | Everyone | Archived drafts from the earlier full backend design |
| `fixtures/` | Everyone | Sample menus, receipts and short recorded footage for tests and the demo |
| `docs/` | Everyone | Mobile plan, benchmarks and notes |

- Keep changes small, one feature per PR into `main`. Use `mobile/<nn>-<feature>` for Flutter work and `ai/<feature>` for vision work, with the corresponding `[mobile]` or `[ai]` title prefix.
- Keep `main` runnable. Run `flutter analyze`, `flutter test` and the native OCR smoke test described in the [mobile guide](apps/mobile/README.md).

---

## 16. Roadmap

- **v0 · Private hackathon demo.** On-device receipt and menu OCR, package label hints, manual confirmations and local history.
- **v1 · Public beta.** Validate local recognition, reliability and privacy with real packaging and operators.
- **v2 · Production.** Evaluate automatic on-device recognition through [wearable trials](docs/mobile-plan.md#7-on-device-catalog-matching). The [91.2% top-1 result](#catalog-augmentation-benchmark) measured still images and cannot establish whether an item went into a bag. Add backend services for multi-device synchronization, merchant accounts, analytics or POS integration as needed.
