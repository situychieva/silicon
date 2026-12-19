# Packing WebSocket contract

> **Status: DRAFT.** Mobile and backend must sign off by hour 2.

Endpoint: `ws://<host>/ws/packing/{session_id}`

**The backend owns the order state.** The phone streams frames and renders whatever the server sends. It never counts items on its own.

All messages are JSON text frames with a `type` field. `ts` is the device's Unix epoch in milliseconds at capture time.

## Client → server

### `frame`

```json
{"type": "frame", "seq": 412, "ts": 1766131200123, "width": 960, "height": 540, "jpeg_b64": "..."}
```

- About 4 fps, landscape, JPEG quality around 70, long edge about 960 px.
- `seq` increases monotonically within a connection. The server can use it to detect dropped frames.
- At about 60 KB per frame this is roughly 300 KB/s. If bandwidth becomes a problem, switch to binary frames.

### `ping`

```json
{"type": "ping", "ts": 1766131200123}
```

Sent every 5 s. The server replies with `{"type": "pong", "ts": <same>}`.

## Server → client

### `state` (full snapshot, the only source of truth for the UI)

Sent right after connecting, after every change, and in reply to `/correct`.

```json
{
  "type": "state",
  "order": {
    "id": 88,
    "number": "1042",
    "status": "PACKING",
    "items": [
      {"product_id": 3, "name": "Cheeseburger", "thumbnail_url": "/media/products/3/thumb.jpg", "expected": 2, "packed": 2},
      {"product_id": 7, "name": "Large Fries", "thumbnail_url": "/media/products/7/thumb.jpg", "expected": 1, "packed": 0}
    ],
    "discrepancies": [
      {"id": 3, "kind": "WRONG", "product_id": 9, "expected_product_id": 5, "message": "Remove Sprite", "resolved": false}
    ]
  }
}
```

- `order` is `null` while no receipt has been matched yet (the app shows "Place receipt").
- `order.status`: `PACKING`, `BLOCKED` (unresolved discrepancy or visibility gap) or `VERIFIED`.
- `items` are listed in receipt order.
- `Discrepancy.kind`: `WRONG`, `EXTRA`, `MISSING`, `UNKNOWN` or `VISIBILITY_GAP`.

### `event` (an action was recognized; used for sound and haptics only)

```json
{"type": "event", "kind": "ADD", "product_id": 3, "ts": 1766131200123, "confidence": 0.93}
```

`kind`: `ADD`, `REMOVE`, `UNCERTAIN` or `BAG_CLOSING`. Each event is followed by a `state`.

### `alert` (a mistake was detected; the app shows the alert screen and speaks it)

```json
{"type": "alert", "discrepancy_id": 3, "kind": "WRONG", "product_id": 9, "expected_product_id": 5, "message": "Remove Sprite"}
```

### `receipt`

```json
{"type": "receipt", "status": "SEARCHING"}
```

`status`: `SEARCHING`, `READING`, `MATCHED` or `FAILED`. A `state` with the new order follows `MATCHED`.

### `status`

```json
{"type": "status", "lag_ms": 1800, "frames_dropped": 0}
```

`lag_ms` is the processing delay. The app shows a warning when it exceeds 5000 ms.

## Connection rules

- On reconnect (same `session_id`), the server immediately sends the current `state`. The client does not replay old frames.
- If the server falls behind, it may drop frames, but it must report them in `status.frames_dropped`.
- If the camera loses visibility or the connection drops mid-order, the server must not auto-verify. It adds a `VISIBILITY_GAP` discrepancy instead.
