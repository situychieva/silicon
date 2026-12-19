# PackCheck

AI-powered delivery packing assistant. A packer wears an iPhone on a neck mount and places the printed receipt beside the bag. The app reads the order, watches the packing, and speaks up if a wrong item goes in or something is missing before handoff. A merchant sets up by importing the menu they already have from screenshots or photos.

**v0 is a private demo on one team-owned iPhone.** Flutter owns the catalog, packing session and verification. Its [vision client](#vision-client) calls OpenAI directly using a temporary key in the private build. Receipt scans work offline. Automatic packing checks and menu import need internet. There is no PackCheck infrastructure to deploy. Keep this build on the demo phone.

This is the 24-hour build plan. Prove hands-free packing with a manually entered catalog first, then add menu import. The current [mobile app](apps/mobile/README.md) runs live packing with OpenAI.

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

This flow is the definition of done for P0. The printed receipt can include catalog products and clearly printed items missing from the catalog. Neither the catalog nor the order has a fixed item limit.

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

**Off-catalog rehearsal #1044.** Replace Coca-Cola with Fanta Orange 0.5 L and leave Fanta out of the catalog. The checklist still starts at 0/5. Pack the bottle with the label visible for the [AI fallback](#off-catalog-items-p0). Repeat with a fresh order number and the size covered. The app should ask the packer to check the size before verifying.

The pitch has three parts:

1. **Set up a restaurant** from delivery-app screenshots, in under a minute. If menu import is not ready by the freeze, we enter the products by hand in advance and say so.
2. **Pack an order** with the script above.
3. **Why it matters**, in [section 13](#13-pitch).

---

## 2. Scope

### P0: must work live

1. Placing a receipt starts one order hands-free. The worn iPhone then samples camera frames for vision requests (mobile plan items 1, 2, 8, 9).
2. The app recognizes any demo catalog product in the packer's hands, even when it isn't on the order.
3. The Dart packing engine updates the checklist automatically through Riverpod (item 10).
4. Wrong, extra and missing items raise a spoken, full-screen alert (item 11).
5. A readable item missing from the catalog stays on the order. AI tries to identify it from the packaging, then asks the packer if uncertain. An incomplete or ambiguous receipt still requires a rescan or manual catalog entry.
6. The order verifies itself when complete. Finish and manual confirmation are the escape hatch when a recognition is missed (item 12).
7. A recorded backup video of the full script.

The local catalog starts empty. In **Restaurant & menu**, add each product with a name and a packaging photo. Save the catalog to make the products available for receipt matching, manual entry and recognition.

### P1: in this order, after the P0 script runs clean

1. Menu import from screenshots and photos, review, save (items 3 to 6).
2. Packaging photos taken in the app (item 7).
3. Recognize two or more units of the same product in one order.
4. Product photos cropped out of the menu images.
5. End-of-pack check of the whole clip ([section 12](#12-fallbacks)).
6. Order history (item 14).
7. After packer confirmation, suggest the receipt name, variant and a packaging frame for merchant review. Only merchant approval adds a product to the catalog.

### Cut or shrunk

| Earlier plan | v0 |
|---|---|
| FastAPI, WebSockets, server database and session synchronization | Direct HTTPS calls to OpenAI. All packing decisions and durable app state stay on the phone. |
| Per-stage import progress, blur detection, per-image retry, adding pages to an import | One model request for all images. The app shows `PROCESSING`, then `REVIEW`. Retry the batch on failure. |
| OpenCV contrast, perspective and blur preprocessing | None. The model reads photographed menus as they are. |
| Dedupe algorithm across screenshots | All images go in one request and the model returns one deduplicated list. |
| 16-frame windows, with the model judging `ADD` and `REMOVE` | One question per frame, with a two-frame check for off-catalog items. Counting stays in code ([section 6](#6-packing-recognition)). |
| Removal and bag-closing detection by vision | Rules: a packed item seen in hand again is removed, and an idle timer says what is missing. |
| Receipt read from the video stream | One full-resolution receipt photo starts the order. Manual entry is the fallback ([section 7](#7-order-source)). |
| 12 tables, order history, aliases | Local SQLite for the catalog, current session and receipt deduplication. No history screen in P0. |
| Three checklist layouts for large orders | Unfinished lines in receipt order, then "+N more". |

---

## 3. Schedule

"Items" are the numbered rows in [`docs/mobile-plan.md`](docs/mobile-plan.md).

| Hours | Mobile UI and camera | AI and vision client | Dart engine and storage | Done when |
|---|---|---|---|---|
| 0–2 | Add private key entry. Test capture, frame sampling and a spoken alert (items 1, 2). Record chest-height clips. | Set up the [demo key](#private-demo-key), connect the direct client and time local receipt reads and frame requests from the iPhone. | Add the rehearsal products, agree on Dart observation types, prepare scripted inputs and clip replay. | The demo receipt is legible from the mount and the go/no-go below is answered |
| 2–5 | Automatic receipt capture, spoken start, frame requests and checklist (items 8, 9, 10) | Separate off-catalog lines from ambiguous reads. Test the frame prompt with packaging photos. | Validate receipts, prevent duplicate starts, count in Dart and persist the session in SQLite. | A printed receipt starts the order and a live pickup ticks a line |
| 5–11 | Rescan, manual entry, alerts, line confirmation, verification and reset (items 8, 11, 12) | Compare Terra and Sol on off-catalog clips. Tune on live runs and save failures for replay. | Handle two-frame checks, corrections, idle reminders, removal, blocked views, recovery and reset. | Five clean wearable runs, the first backup video and both outcomes of #1044 rehearsed |
| 11–15 | Restaurant setup, menu batch, review, packaging photos (items 3 to 7, trimmed as in [section 8](#8-menu-import)) | Menu extraction prompt and schema. | Save reviewed catalog and photo references locally. | A receipt starts an order against the imported catalog |
| 15–18 | Integration and polish on the demo path only (item 13) | Accuracy numbers for the pitch | Test interruption and restart on the phone | Run on the phone alone, then mirror the screen. **Freeze at 18.** |
| 18–24 | Rehearsals and demo mode (item 15) | Report measured accuracy and alert times | Replay any failures and check counts | Ten rehearsals, nine clean runs and a backup video ready with logistics |

**Go/no-go at hour 2.** Pull about 50 frames from the clips and label them by hand: which product is in the hands, or none. Continue as planned if the model is right on about 9 in 10 and a request takes under about 2 seconds. Otherwise change approach before building more: first the same app with the phone on a stand at chest height, then the end-of-pack check in [section 12](#12-fallbacks). Both numbers are starting thresholds, not measurements.

Record the backup video the first time the script works end to end, and replace it whenever a better run happens.

---

## 4. Who owns what

| Owner | Owns |
|---|---|
| Mobile UI and camera | Private developer settings, capture, frame sampling, manual entry, screens and native iOS speech. [Mobile plan](docs/mobile-plan.md). |
| AI and vision client | Build the OpenAI adapter in Dart, define prompts and response schemas, label clips and measure accuracy and latency. The key owner sets spend limits and revokes the key after the demo. |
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
| Network | Test direct OpenAI calls from the phone on venue Wi-Fi and cellular data. |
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

1. During an active order the phone samples JPEGs from the camera and numbers them in capture order.
2. The [vision client](#vision-client) sends each selected frame and compact catalog references directly to `gpt-6.1-terra`. Only an unknown item on an order with off-catalog lines can trigger a second pass.
3. The app applies observations in capture order. Pure Dart rules produce counts, alerts and verification. Riverpod exposes the resulting session to the UI.

The regular pass gets the catalog names and packaging photos. Neither pass receives the extracted order. Both must use only evidence on the item in hand and ignore any receipt visible on the counter.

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

### Off-catalog items (P0)

1. **Keep the normal checks running.** Catalog matches follow the usual rules, including wrong and extra products. If the order has an off-catalog line and Terra sees an unknown item in hand for two consecutive analyzed frames, send both JPEGs in one [multi-image request](https://developers.openai.com/api/docs/guides/images-vision) per pickup. Start with Terra at `detail: high` and low reasoning effort. Keep processing incoming frames.
2. **Read the package independently.** Ask for the visible label text, product name and variant in each frame. Return null for anything unclear. Both views must show the same single item and support exactly one off-catalog line, including any printed size or flavor. “Fanta Orange 500 ml” can match “Fanta Orange 0.5 L”. An orange bottle alone cannot.
3. **Check the packing action.** Apply the usual in-hand, over-bag and disappearance rules to the identified line, including frames received while waiting. A label match alone never increments a count. A withdrawn item counts zero. A completed line still participates in extra and removal checks. A clearly different product or size absent from the entire order triggers `WRONG` over the bag.
4. **Ask when unsure.** If the item reaches the bag and the evidence is ambiguous or the request fails, raise `UNKNOWN`. Allow at most four seconds from first seeing it over the bag for a result, leaving time for the spoken alert. The packer confirms one unit on a specific line or says the item was not packed. Never assign an item just because one line remains.

Hold verification while a check is pending. Finish sends pending checks to manual review. Apply each result once to the original order and pickup. Ignore late replies after timeout, correction, withdrawal, a visibility gap or reset.

### The rules

Every value is a starting point to tune on the clips.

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

Counting and precise spatial judgment are [documented weak spots](https://developers.openai.com/api/docs/guides/images-vision#limitations) of the vision models, which is why they live in code we can replay and debug. Naming a product in a hand is what the model is good at.

### Model settings for the regular frame stream

| Setting | Starting value | Why |
|---|---|---|
| Model | [`gpt-6.1-terra`](https://developers.openai.com/api/docs/models/gpt-6.1-terra) | Takes images, not video. Its docs name matching product photos to catalog entries as a use. |
| Reasoning effort | `none` | The default is `medium`, which slows every frame |
| Frame detail | `detail: low` | About 170 tokens for a 960×540 frame instead of about 610. Raise it if small items are missed. |
| References | One compact 512×288 packaging photo per product on a plain background at `detail: low`, same order every request | Cut request size by 82% in the [benchmark](#packing-latency-benchmark). Check that real labels stay legible. |
| Request layout | Instructions and reference photos in the first `developer` message, explicit cache breakpoint at its end, live frame last | Reuse the catalog at 5% of the regular input price. |
| Output | Structured Outputs with the schema above | No parsing code |
| Ordering | Send requests concurrently and apply answers in frame order (`seq`) | Sustain two requests per second while preserving the order the rules depend on. |
| Service tier | Standard (`service_tier: "default"`) | Try `"fast"` if live feedback is too slow. It doubles the price. |

Frame detail estimates use the patch rule documented for the GPT-6 family. Check `usage` with the real catalog before relying on them.

Each product adds a reference photo to every request. Measure input tokens per request with the full demo catalog and multiply by 120 at two requests per second to estimate tokens per minute. Cached tokens still count toward the tokens-per-minute limit, so check the key's limit in the first hour.

### Packing latency benchmark

**Start with Standard and compact references.** Median item confirmation took 2.58 seconds. With the same compact references, Fast saved about 0.3 seconds at twice the cost.

On 19 December 2026 we sent 480 timed frames to the live Terra API on one Mac. Each setting had two 30-second runs at 2 frames per second, with five simulated drops per run. We reversed the order of the settings for the second round. The 960×540 camera frames stayed the same. Switching the six synthetic references from 960×540 to 512×288 on a plain background reduced the average request from 743 KB to 136 KB.

| Tier | References | API median | API p95 | Median item confirmation | Slowest confirmation | Cost per bag |
|---|---|---:|---:|---:|---:|---:|
| Standard | Original | 2.04 s | 5.86 s | 4.95 s | 12.90 s | $0.0453 |
| Fast | Original | 1.42 s | 3.09 s | 2.38 s | 7.61 s | $0.0906 |
| **Standard** | **Compact** | **1.75 s** | **2.76 s** | **2.58 s** | **3.49 s** | **$0.0453** |
| Fast | Compact | 1.63 s | 2.76 s | 2.28 s | 3.15 s | $0.0906 |

API times measure the round trip for each frame. Item times run from a simulated drop halfway between samples to the second empty-hand result in sequence. That takes 0.75 seconds of sampling plus the time to receive that result and any earlier frames still pending. One 12.65-second request delayed several later results.

Only 88 of 120 compact Standard requests finished within two seconds. The Mac simulation excluded phone capture, audio and off-catalog checks. At hour 2, use real packaging to measure upload size and time from phone capture through OpenAI to a spoken test alert. Repeat with the live rules in place to measure drop-to-beep delay and time to the spoken wrong-item alert.

The [request log](docs/benchmarks/terra-2026-12-19.csv) covers the 480 frames, four warmups, two receipt scans and one connectivity test. Estimated spend was $0.39 in total. To reproduce the table, group `stream` rows by tier and references. Use `http_s` for API times and add 0.75 seconds to `ordered_lag_s` at frames 10, 22, 34, 46 and 58 of each run for item times. Each bag includes 60 frames and one receipt at the same tier.

### Expected API cost per bag

**Local receipts cost no API tokens.** At the measured Standard rate below, 60 cached frames cost about $0.027 before retries and label checks. The following benchmark includes the earlier cloud receipt read.

**Budget $0.05 per bag** for a 30-second pack with the demo catalog. At 1,000 bags a day, that rounded estimate comes to $50 a day or $1,500 over 30 days. These are projections until we measure real packs.

| Packing time | Frames analyzed | Estimated cost including receipt |
|---|---:|---:|
| 15 seconds | 30 | $0.032 |
| 30 seconds | 60 | $0.045 |
| 60 seconds | 120 | $0.072 |

The projections use benchmark token counts and [GPT-6.1 Terra standard rates](https://developers.openai.com/api/docs/models/gpt-6.1-terra) per million tokens ($1 input, $0.05 cached input, $1.25 for 30-minute cache writes and $5 output).

- Add one 12 MP receipt scan per bag. The single Standard scan took 4.01 seconds and cost $0.0186.
- Add $0.000445 per frame on average. All 480 timed frames reused 1,221 cached tokens after warmup, with 181 new input tokens and 40–41 output tokens each.
- A 30-second, five-item bag averages about $0.009 per item including the receipt. A cold start adds about $0.0015 for the first cache write.

With caching disabled for all requests, the same token counts would cost about $0.11 per 30-second bag. A larger catalog, retries and off-catalog checks can raise the cost. Menu import is a separate setup expense.

### Compare once, early

Use the earlier 16-frame approach as a replay comparison only. The live packing engine decides `ADD` and `REMOVE` in Dart.

For the second pass, compare Terra with [GPT-6.2 Sol](https://developers.openai.com/api/docs/models/gpt-6.2-sol) in replay using the same frame pairs, prompt, image detail and reasoning effort. Record correct automatic matches, false matches, manual checks, time to feedback and cost per order. Exclude any model with a false match or an alert taking five seconds or longer. Choose the qualifying model with more correct matches, keeping Terra on a tie. Run only the selected model for each live second pass. If neither qualifies, require manual checks for off-catalog items.

### On-device catalog matching

**Post-demo trial for v2.** Start with one clear photo of the actual package per product variant. During onboarding, generate 20 additional views of each photo by changing rotation, framing, zoom, perspective, lighting and blur. Use MobileCLIP-S0 to encode each view, including the original, as a vector of numbers (an embedding). Store the 21 embeddings on the phone.

During packing, encode each held item once per analyzed frame. Search the merchant's **entire catalog** so an unexpected Sprite can still surface on a Coca-Cola order. Rank each product by its closest view and keep the top three distinct products. In the [post-demo trial](docs/mobile-plan.md#7-on-device-catalog-matching), run this alongside Terra. Local predictions cannot tick a line, clear an alert or verify an order.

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

1. **Place the receipt.** With no active order, the phone shows "Place receipt beside bag". When the receipt is steady, the phone captures one full-resolution JPEG and waits for the read to finish before taking another.
2. **Read the whole order.** Run [on-device text recognition](apps/mobile/README.md#on-device-receipts) on the photo. Match the order number and item rows locally. Include a printed footer, preferably the total unit count. Distinguish unique catalog matches, clear off-catalog items, ambiguous matches and cropped or unreadable text.
3. **Start packing.** The Dart engine requires an order number, at least one item and positive whole quantities. Keep each clear off-catalog item on this order only with `product_id: null`. Once every line is accounted for, save the order and its number together in SQLite. Start frame analysis and announce the order number and total quantity once, including off-catalog items.
4. **Wait for the next receipt.** After verification the phone stops frame requests, clears the active order and waits for the old receipt to leave view. Keep used numbers for the session so retries, app restarts and repeat scans cannot start the same number twice.

### If the receipt is incomplete or ambiguous

Keep the order empty. Never skip an uncertain line or guess a variant. For example, “Cola” with two possible catalog sizes needs clarification. Ask the packer to reposition the receipt for another photo. If the entire order is available in the catalog, the packer can also enter it by hand. The same duplicate checks apply.

### Check legibility in the first two hours

At chest height a 960-pixel packing frame covers about 80 cm of counter, leaving roughly 3 pixels per 2–3 mm character. That estimate is why the app takes a separate still. Print the demo order at 10, 14, 18 and 24 pt, photograph each from the mount and use the smallest size that reliably gives the correct number and every line.

---

## 8. Menu import

### Flow

1. Open **Restaurant & menu**. The restaurant name is optional.
2. Pick screenshots from the gallery, photograph printed pages, or both. The app re-encodes to JPEG and caps the long edge at about 2,000 px.
3. Send the batch in one vision request. Show `PROCESSING` while it runs and open `REVIEW` with the deduplicated product list. Keep the selected images available for retry if it fails.
4. Rename, correct prices, remove or add products. Save the reviewed catalog in one SQLite transaction.
5. Store new packaging photos on the phone and link them to their product variants.

Target for a small menu: from the first screenshot to a saved catalog in under three minutes.

### Extraction rules

- Names stay in the menu's own language: Uzbek, Russian or English.
- Sizes and variants stay separate products: Coca-Cola 0.5 L and 1 L are two.
- A product that appears on overlapping screenshots appears once.
- A field that cannot be read is empty. Nothing is invented.
- Conflicting prices for the same product set `needs_review`.

### Packaging photos

Menu photos do not identify packaged food. A plated cheeseburger looks nothing like a wrapped one. Collect one packaging photo per unbranded catalog item and flag any missing photos for review. A clearly labeled bottle can also be checked without a reference via the off-catalog flow. An unmarked wrapper requires a packer check.

For [local matching](#on-device-catalog-matching), photograph each variant against a plain background with the name, size and flavor visible. Retake a photo if glare or fingers hide the distinguishing mark. Keep the original for the catalog. The extra views stay on the device and never enter the Terra prompt.

In the demo the presenter photographs one item live. The rest are done beforehand.

### Later

Cropping product photos out of the menu images is P1. Until then the app shows placeholders for missing menu photos.

---

## 9. App screens

### Packing mode, landscape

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

Merchant mode also holds the restaurant name and menu upload. "Save & start packing" opens the receipt scanner. Manual order entry is available from the failed scan screen.

---

## 10. Architecture and contracts

The iPhone owns one packing session. v0 needs no PackCheck login, proxy, application server or remote database. Receipt stills are processed locally. Packing frames (which may include the paper), packaging references and menu images go to OpenAI when cloud recognition is enabled.

```mermaid
flowchart LR
    subgraph Phone["iPhone · Flutter"]
        Camera[Camera and photo picker] --> Client[VisionClient]
        Catalog[Local catalog and photos] --> Client
        Client -->|Receipt, frame and label results| Engine[Pure Dart packing engine]
        Client -->|Menu draft| Review[Merchant review]
        Review -->|Save| Catalog
        Engine --> Session[Riverpod session]
        Session -->|Manual corrections| Engine
        Session <--> DB[(Local SQLite)]
        Catalog <--> DB
        Session --> UI[Checklist, alerts and iOS speech]
    end
    Client <-->|Frames, labels and menus over HTTPS| AI[OpenAI Responses API]
```

### What runs on the phone

| Responsibility | v0 choice |
|---|---|
| Catalog | Save products in SQLite and packaging photos in app storage. Preserve merchant edits across launches. |
| Capture and networking | Flutter camera and photo picker. A dedicated Dio client sends individual requests to OpenAI. |
| Packing | Pure Dart validates receipts and turns observations, elapsed time and packer corrections into counts, alerts and verification. |
| Session | A Riverpod controller saves accepted changes locally and publishes the checklist. Restore the active order, counts, unresolved checks and used receipt numbers from SQLite. |
| Feedback | Native iOS text-to-speech via `flutter_tts`, plus beeps, haptics and the [packing screens](#9-app-screens). |

### Vision client

Define a Dart `VisionClient` interface with four operations. For v0, `OpenAiVisionClient` delegates receipt reads to local OCR. For the other operations it builds the prompts, selects the model and output schema, and calls the [Responses API](https://developers.openai.com/api/docs/guides/images-vision) at `POST https://api.openai.com/v1/responses`. It validates the result and returns typed data and usage. Order state, frame sequencing and pickup identity stay in Dart.

| Operation | Input | Client returns |
|---|---|---|
| `receipt` | Receipt JPEG and catalog, on device only | Order number, printed lines, quantities, match and readability flags |
| `frame` | One sampled JPEG and compact references for the full catalog | [In-hand items, bag and visibility observations](#the-question-per-frame) |
| `label` | Two frames of the same unknown pickup | Visible label text, name and variant for each view |
| `menu` (P1) | Batch of menu photos or screenshots | Deduplicated product drafts and review flags |

Return a clear error on refusal, invalid output, rate limit or timeout. A failed observation must never count as empty hands.

The [REST](contracts/api.md) and [WebSocket](contracts/ws-packing.md) drafts describe the earlier server design. They are archived. Use the table above and the [mobile session flow](docs/mobile-plan.md#3-packing-session-and-vision-requests) for v0.

### Private demo key

[OpenAI advises against using API keys in mobile apps](https://help.openai.com/en/articles/5112595-best-practices-for-api-key-safety). A key in a running app can still be extracted. Limit this exception to the developer's own demo phone and replace the direct client before distributing any build.

1. **Before rehearsal**, create a temporary key for a dedicated demo project. Limit its permissions and lifetime, set a spend limit with hard enforcement where available and monitor usage. Alerts alone do not stop requests.
2. **Before building**, put the key in the git-ignored `apps/mobile/dart_defines.local.json` and build with `--dart-define-from-file`. The app has no key-entry screen. Keep the key out of source, assets, SQLite, logs and crash reports, and never share the build.
3. **After an app restart**, restore the order locally. The built-in key is there from the first screen, so live calls resume. Receipt scans and manual checks need no key.
4. **After the demo**, revoke the key in OpenAI and remove the build from the phone.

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

Replay recorded JPEGs through the same vision client and Dart engine used by the camera. Compare actual and expected events, count passing clips and report median request time. Repeat after every prompt or rule change.

Unit-test the counting rules with scripted answers and no API calls. Include timeout followed by a late match, repeated manual confirmation, Finish while waiting and a reply from a previous order. No case may double-count, skip a unit or verify with a pending check.

Test receipts with local OCR and mock OpenAI responses for frames, labels and menus. Verify that missing or rejected credentials stop live calls without exposing the key. Interrupt connectivity mid-pickup and relaunch the app. Check that counts and the saved key survive. Require a check for the gap and ignore stale responses. Rehearse once on cellular with the laptop off.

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

During rehearsals, time local receipt reads and log API `usage` for each frame, retry and off-catalog check. Price uncached input, cache writes, cache reads and output separately. Divide total API spend by completed bags and compare it with the [per-bag estimate](#expected-api-cost-per-bag).

---

## 12. Fallbacks

| Problem | Fallback |
|---|---|
| The mount is late or swings too much | The same app with the phone on a stand at chest height |
| Recognition fails the hour-2 check | The stand first. Then the end-of-pack check below. |
| The live loop is too slow | Fewer frames per second, smaller frames, Fast mode. Then the end-of-pack check. |
| A recognition is missed during the live demo | Finish, confirm the item by hand, carry on |
| The receipt is unreadable or ambiguous | Reposition and rescan. Manual entry is available for a complete catalog order. |
| A clearly printed product is absent from the catalog | Keep it on the checklist. Try the two-frame check, then ask the packer if it remains uncertain. |
| Menu import is not ready or fails on stage | Use the manually entered catalog and say so |
| Venue Wi-Fi fails | Switch the phone to cellular data |
| AirPlay fails | USB cable and QuickTime Player, New Movie Recording, with the iPhone as the camera |
| Live recognition is unreliable at the venue | Replay recorded frames through the same pipeline (`FrameSource` in the mobile plan), labeled as recorded |
| Internet or OpenAI is down | Pause automatic recognition, preserve local progress and offer manual checks. Use the labeled backup video for the presentation. |

**End-of-pack check (untested P1 contingency).** If the live loop fails the early check, test sending a whole clip directly to GPT-6.3 Astra with the [`video_read` tool](https://developers.openai.com/api/docs/guides/tools-video-understanding). Check upload limits and latency first. This would catch mistakes before handoff without an instant alert and would require adding a video operation to the client.

---

## 13. Pitch

**PackCheck turns a restaurant's existing menu and an ordinary smartphone into a delivery quality check.**

- No POS integration.
- No cameras to install.
- No model training.
- Setup from the menu the restaurant already has.
- The packer places the receipt beside the bag and packs hands-free. Manual entry is available if the receipt cannot be read.
- A missing catalog entry stays on the checklist. The app can read a visible package label or ask the packer for confirmation.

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

Keep the private v0 demo on the team's iPhone. Validate live recognition and review privacy before testing real orders. Independent merchant use requires [v1's API proxy](#16-roadmap) with production access controls.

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

One check covers one bag. The [30-second demo estimate](#expected-api-cost-per-bag) of $0.05 converts to about 610 UZS at [12,168.34 UZS/USD on 18 December 2026](https://cbu.uz/uz/arkhiv-kursov-valyut/json/USD/2026-12-18/). The receipt scan alone cost $0.0186 (~226 UZS). Test local receipt reading and item recognition on the phone, counting cloud fallbacks and retries toward the 35 UZS average. [Delever's kitchen display module](https://delever.io/pricing) lists at 390,000 UZS/month, a local price reference for a different product.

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
| `apps/mobile/` | Mobile, AI and engine | Flutter screens, camera, vision client, Dart rules, local data and tests |
| `apps/backend/` | Future v1 work | Reserved for the public beta proxy. No v0 deployment. |
| `contracts/` | Everyone | Archived drafts from the earlier full backend design |
| `fixtures/` | Everyone | Sample menus, receipts and short recorded footage for tests and the demo |
| `docs/` | Everyone | Mobile plan, benchmarks and notes |

- Keep changes small, one feature per PR into `main`. Use `mobile/<nn>-<feature>` for Flutter work and `ai/<feature>` for vision work, with the corresponding `[mobile]` or `[ai]` title prefix.
- Agree on the [vision inputs and outputs](#vision-client) in the first two hours. Update the table and client tests together when they change.
- Keep `main` runnable. Run `flutter analyze` and `flutter test` with mocked OpenAI responses.

---

## 16. Roadmap

- **v0 · Private hackathon demo.** One phone, local state and direct OpenAI calls. P0 and P1 are priorities within v0. Packing comes first, then menu import.
- **v1 · Public beta.** Replace the direct adapter with `ProxyVisionClient` behind the same interface. Remove key entry from distributed builds. A stateless function holds the OpenAI key, owns prompts and schemas, and enforces access, rate and upload limits. Packing rules stay in Dart.
- **v2 · Production.** Add on-device recognition with cloud fallback once [wearable trials](docs/mobile-plan.md#7-on-device-catalog-matching) pass. The [91.2% top-1 result](#catalog-augmentation-benchmark) measured still images and cannot establish whether an item went into a bag. Add backend services for multi-device synchronization, merchant accounts, analytics or POS integration as needed.
