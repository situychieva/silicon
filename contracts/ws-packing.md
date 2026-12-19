# Packing WebSocket contract

> **Archived design.** v0 uses [direct OpenAI requests](../README.md#vision-client) and a [Dart packing engine](../docs/mobile-plan.md#3-packing-session-and-vision-requests). The WebSocket protocol below is historical.

Endpoint: `ws://<host>/ws/packing/{session_id}`

**The backend owns the order state.** The phone streams frames and renders whatever the server sends. It never counts items on its own.

All messages are JSON text frames with a `type` field. `ts` is the device's Unix epoch in milliseconds at capture time.

## Client → server

### `frame`

```json
{"type": "frame", "seq": 412, "ts": 1766131200123, "width": 960, "height": 540, "jpeg_b64": "..."}
```

- Stream only during an active order (`PACKING` or `BLOCKED`). The idle phone sends a full-resolution still via [REST](api.md#packing) when it sees a steady receipt.
- About 4 fps, landscape, JPEG quality around 70, long edge about 960 px. The backend decides how many frames to analyze.
- `seq` increases monotonically within a connection. The server can use it to detect dropped frames.
- At about 60 KB per frame this is roughly 300 KB/s. If bandwidth becomes a problem, switch to binary frames.

### `ping`

```json
{"type": "ping", "ts": 1766131200123}
```

Sent every 5 s. The server replies with `{"type": "pong", "ts": <same>}`.

## Server → client

### `state` (full snapshot, the only source of truth for the UI)

Sent right after connecting, after every change, and in reply to `/correct`. This example shows the first snapshot after matching receipt #1042.

```json
{
  "type": "state",
  "order": {
    "id": 88,
    "number": "1042",
    "status": "PACKING",
    "items": [
      {"line_id": 11, "product_id": 3, "name": "Cheeseburger", "thumbnail_url": "/media/products/3/thumb.jpg", "expected": 1, "packed": 0},
      {"line_id": 12, "product_id": 5, "name": "French fries", "thumbnail_url": "/media/products/5/thumb.jpg", "expected": 1, "packed": 0},
      {"line_id": 13, "product_id": 11, "name": "Chicken nuggets", "thumbnail_url": "/media/products/11/thumb.jpg", "expected": 1, "packed": 0},
      {"line_id": 14, "product_id": 13, "name": "Apple pie", "thumbnail_url": "/media/products/13/thumb.jpg", "expected": 1, "packed": 0},
      {"line_id": 15, "product_id": 7, "name": "Coca-Cola", "variant": "0.5 L", "thumbnail_url": "/media/products/7/thumb.jpg", "expected": 1, "packed": 0}
    ],
    "discrepancies": []
  }
}
```

- `order` stays `null` until a receipt matches or manual entry succeeds. On the first `PACKING` state for a new order ID, show the checklist, start streaming and announce the order number and total expected quantity once.
- `order.status`: `PACKING`, `BLOCKED` (unresolved discrepancy or visibility gap) or `VERIFIED`.
- On `VERIFIED`, stop streaming and show success. The backend then sends `{"type":"state","order":null}` and `SEARCHING` in the same session. Wait for the previous receipt to leave view before capturing another.
- Each checklist row has an integer `line_id` stable across snapshots and reconnects. The backend groups identical products in first appearance order, using the printed name and variant together for off-catalog items. The phone keys rows by `line_id` and includes all expected quantities in progress.
- A null `product_id` identifies an order-only item. Show its name and variant (when present) with a placeholder image. It follows the same packing, reminder and verification rules as catalog items.
- `Discrepancy.kind`: `WRONG`, `EXTRA`, `MISSING`, `UNKNOWN` or `VISIBILITY_GAP`.

Example final checklist row for #1044, where Fanta is absent from the catalog.

```json
{"line_id": 25, "product_id": null, "name": "Fanta Orange", "variant": "0.5 L", "thumbnail_url": null, "expected": 1, "packed": 0}
```

Events, alerts and discrepancies that refer to an order line carry its `line_id` and nullable `product_id`. Omit `line_id` when the item has no known line, such as a wrong product or an unidentified package. A `WRONG` alert for a clearly different off-catalog package uses `product_id: null` and names the observed product and variant in the message.

If the packer holds Sprite over the bag, the next snapshot includes this entry in `discrepancies`.

```json
{"id": 3, "kind": "WRONG", "product_id": 9, "expected_product_id": 7, "message": "Remove Sprite", "resolved": false}
```

### `event` (an action was recognized; used for sound and haptics only)

```json
{"type": "event", "kind": "ADD", "line_id": 11, "product_id": 3, "ts": 1766131200123, "confidence": 0.93}
```

`kind`: `ADD`, `REMOVE`, `UNCERTAIN` or `BAG_CLOSING`. Each event is followed by a `state`.

### `alert` (a mistake was detected; the app shows the alert screen and speaks it)

```json
{"type": "alert", "discrepancy_id": 3, "kind": "WRONG", "product_id": 9, "expected_product_id": 7, "message": "Remove Sprite"}
```

If the [second pass](../README.md#off-catalog-items-p0) cannot identify what went into the bag, send one `UNKNOWN` alert and a `BLOCKED` snapshot with the unresolved discrepancy. Keep streaming. The packer can [confirm the actual line](api.md#manual-confirmation-p0) or say nothing was added. A reconnect restores the open check from `state`.

```json
{"type": "alert", "discrepancy_id": 4, "kind": "UNKNOWN", "product_id": null, "message": "Check the package. Which item did you pack?"}
```

### `receipt`

```json
{"type": "receipt", "status": "SEARCHING"}
```

| `status` | App behavior |
|---|---|
| `SEARCHING` | Show "Place receipt beside bag" and watch the preview for a steady receipt. |
| `READING` | Show "Reading receipt…" and pause capture while the backend processes the photo. |
| `MATCHED` | The complete receipt was accepted, including any off-catalog lines. Wait for the following `state` before starting packing. |
| `FAILED` | No order was created. Use `reason` to decide what to show. |

```json
{"type": "receipt", "status": "FAILED", "reason": "UNMATCHED"}
```

For `UNREADABLE` (missing or unclear order number, lines or quantities) or `UNMATCHED` (ambiguous product or variant), prompt for a repositioned receipt and offer manual catalog entry. A clearly identified product absent from the catalog is accepted. For `DUPLICATE`, wait for a different receipt. Never resubmit an unchanged photo on a timer.

### `status`

```json
{"type": "status", "lag_ms": 1800, "frames_dropped": 0}
```

`lag_ms` is the processing delay. The app shows a warning when it exceeds 5000 ms.

## Connection rules

- On reconnect (same `session_id`), the server immediately sends the current `state` and, if idle or reading, the current `receipt` status. Resume the existing order without restarting it, repeating the announcement or replaying old frames.
- If the server falls behind, it may drop frames, but it must report them in `status.frames_dropped`.
- If the camera loses visibility or the connection drops mid-order, the server must not auto-verify. It adds a `VISIBILITY_GAP` discrepancy instead.
