# REST API contract

> **Status: DRAFT.** Mobile and backend must sign off by hour 2. Change it only through a PR that touches this file.

## Conventions

- JSON bodies use `snake_case`. IDs are integers. Timestamps are ISO-8601 UTC strings.
- Prices are integers in whole currency units: `28000`. `currency` is an ISO code, default `"UZS"`.
- Image URLs are relative to the API base (`/media/...`). The app prefixes them with `API_BASE_URL`.
- Errors use FastAPI's default shape `{"detail": "..."}` with a meaningful HTTP status.
- No auth in the MVP. The app stores `merchant_id` locally and sends it where it is needed.

## Shared objects

### Product

```json
{
  "id": 7,
  "merchant_id": 1,
  "name": "Coca-Cola",
  "category": "Drinks",
  "price": 9000,
  "currency": "UZS",
  "description": null,
  "variant": "0.5L",
  "aliases": ["Cola 0.5", "Кола 0.5"],
  "menu_image_url": "/media/products/7/menu.jpg",
  "packaging_image_url": null,
  "thumbnail_url": "/media/products/7/thumb.jpg",
  "status": "ACTIVE"
}
```

`status` is `ACTIVE` or `DRAFT`. A draft is an ambiguous entry the merchant has not fixed yet.

### Import item (a product draft that has not been saved yet)

```json
{
  "id": 31,
  "name": "Double Cheeseburger",
  "category": "Burgers",
  "price": 39000,
  "currency": "UZS",
  "description": "Double beef patty with cheese",
  "variant": null,
  "aliases": [],
  "image_url": "/media/imports/5/items/31.jpg",
  "needs_review": true,
  "review_reasons": ["CONFLICTING_PRICE"],
  "source_image_ids": [101, 102]
}
```

`review_reasons` can contain `CONFLICTING_PRICE`, `AMBIGUOUS_PHOTO`, `LOW_CONFIDENCE` and `POSSIBLE_DUPLICATE`.
Fields that could not be extracted are `null`. Values are never invented.

## Merchants

| Method | Path | Body | Response |
|---|---|---|---|
| `POST` | `/merchants` | `{"name": "Burger House"}` | `201` Merchant |
| `GET` | `/merchants/{id}` | — | `200` Merchant |

```json
{"id": 1, "name": "Burger House", "has_inventory": false, "created_at": "2026-12-19T08:00:00Z"}
```

The app reads `has_inventory` on launch to choose between onboarding and inventory.

## Menu imports

### `POST /menu-imports` (multipart)

Fields: `merchant_id` (int), `images` (one or more files, JPEG/PNG/HEIC).
Returns **`202` immediately**. Processing continues asynchronously.

```json
{"id": 5, "status": "PROCESSING"}
```

Returns `409` if the merchant already has approved inventory (the initial import cannot overwrite it).

### `POST /menu-imports/{id}/images` (multipart)

Adds more pages to an import that is in `REVIEW` or `RETRY_REQUIRED`. The import goes back to `PROCESSING`.

### `GET /menu-imports/{id}`

The app polls this every 1–2 s while `status` is `PROCESSING`.

```json
{
  "id": 5,
  "merchant_id": 1,
  "status": "PROCESSING",
  "progress": {
    "stage": "EXTRACTING_PHOTOS",
    "images_total": 6,
    "images_done": 6,
    "images_failed": 0,
    "products_found": 42,
    "duplicates_merged": 8
  },
  "images": [
    {"id": 101, "status": "DONE", "error": null, "url": "/media/imports/5/101.jpg"},
    {"id": 102, "status": "BLURRY", "error": "Image too blurry, retake", "url": "/media/imports/5/102.jpg"}
  ],
  "items": []
}
```

- `status`: `PROCESSING` → `REVIEW`, or `RETRY_REQUIRED`. After a successful confirm it becomes `SAVED`.
- `progress.stage`: `ANALYZING` → `EXTRACTING_PRODUCTS` → `EXTRACTING_PHOTOS` → `DEDUPLICATING` → `DONE`.
- `images[].status`: `PENDING`, `PROCESSING`, `DONE`, `FAILED` or `BLURRY`.
- `items` is filled once `status` is `REVIEW`.
- Progress numbers must be real counts, not estimates.

### `POST /menu-imports/{id}/retry`

Body: `{"image_ids": [102]}`, or `{}` to retry every failed image. Returns `202`.

### `POST /menu-imports/{id}/confirm`

Header: **`Idempotency-Key: <uuid>`**. The same key with the same body returns the same result and creates no duplicates.

The app sends the **final edited list**. Items the merchant removed are left out. Items added by hand have `import_item_id: null`.

```json
{
  "items": [
    {"import_item_id": 31, "name": "Double Cheeseburger", "category": "Burgers", "price": 39000,
     "currency": "UZS", "description": null, "variant": null, "aliases": [], "status": "ACTIVE"},
    {"import_item_id": null, "name": "Ketchup", "category": "Sauces", "price": 2000,
     "currency": "UZS", "description": null, "variant": null, "aliases": [], "status": "ACTIVE"}
  ]
}
```

Response `200`: `{"products": [Product, ...]}`. The save is atomic: either every product is saved or none is.

## Products

| Method | Path | Body | Response |
|---|---|---|---|
| `GET` | `/products?merchant_id=1` | — | `200` `[Product]` |
| `POST` | `/products` | Product fields + `merchant_id` | `201` Product |
| `PATCH` | `/products/{id}` | Any subset of the editable fields | `200` Product |
| `POST` | `/products/{id}/images` | multipart: `kind` = `MENU` \| `PACKAGING`, `file` | `200` Product |

## Packing

A **session** is one packer's shift and spans many orders. Live traffic goes over the WebSocket (see [`ws-packing.md`](ws-packing.md)).

| Method | Path | Body | Response |
|---|---|---|---|
| `POST` | `/sessions` | `{"merchant_id": 1}` | `201` `{"id": 12, "status": "ACTIVE", "ws_path": "/ws/packing/12"}` |
| `GET` | `/sessions/{id}` | — | `200` `{"id": 12, "status": "ACTIVE", "state": <WS state payload>}` |
| `POST` | `/sessions/{id}/receipt` | multipart `file`, one full-resolution JPEG | `202` `{"status": "READING"}` |
| `POST` | `/sessions/{id}/orders` | Manual fallback, see below | `201` `{"order_id": 88}` |
| `POST` | `/sessions/{id}/verify` | `{}` | `200` `{"verified": true}` or `{"verified": false, "blocking": [Discrepancy]}` |
| `POST` | `/sessions/{id}/correct` | `{"discrepancy_id": 3, "resolution": "CONFIRM_ADDED" \| "CONFIRM_NOT_ADDED" \| "DISMISS", "product_id": 7}` | `200` WS state payload |
| `GET` | `/orders?merchant_id=1` | — | `200` `[Order summary]` |
| `GET` | `/orders/{id}` | — | `200` Order with items, events and discrepancies |

`Discrepancy` is defined in [`ws-packing.md`](ws-packing.md).

### Starting an order (P0)

**Default.** The phone automatically uploads the receipt while the session is idle. A `202` accepts the photo for processing. The backend extracts the printed order number and matches every item, including its variant and quantity, against the merchant's catalog. The [WebSocket receipt messages](ws-packing.md#receipt) report the outcome. Only a complete match creates an order.

**Manual fallback.** If a receipt cannot be read or matched, the app can submit the complete order to `POST /sessions/{id}/orders`. Each product ID identifies a specific catalog variant.

```json
{
  "number": "1042",
  "items": [
    {"product_id": 3, "quantity": 1},
    {"product_id": 5, "quantity": 1},
    {"product_id": 11, "quantity": 1},
    {"product_id": 13, "quantity": 1},
    {"product_id": 7, "quantity": 1}
  ]
}
```

Both paths require a nonempty order number, at least one item, valid catalog IDs and positive integer quantities. Invalid manual input returns `422`. Both paths publish the initial `PACKING` state with all packed counts at zero.

Allow one receipt read or active order per session. Return `409` if another start is attempted during a read or while an order is active. At creation, atomically enforce uniqueness of `(session_id, number)` across both paths, including verified orders. A duplicate number found during an accepted read produces `FAILED` with reason `DUPLICATE`. A duplicate manual submission returns `409`. Neither changes the existing order.
