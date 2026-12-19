# Packaging recognition benchmarks · 19 December 2026

For the [mobile trial](../mobile-plan.md#7-on-device-catalog-matching), try **MobileCLIP-S0 with one clear packaging photo per variant**. Compare the original alone, the original plus four zoom levels, and the original plus all 20 variations. Keep Terra responsible for live observations while measuring local suggestions.

## Model comparison

The [96 model configurations](image-matching-2026-12-19.csv) cover two catalog sizes, one, three or five reference photos, full images or center crops, and four encoder settings with and without optical character recognition (OCR). These rows use five in-store photos per product, the central 60% of each image's width and height, and no augmentation.

| Encoder | 6 products, top 1 | 31 products, top 1 | 31 products, top 3 | Median | p95 |
|---|---:|---:|---:|---:|---:|
| MobileNetV3 Large | 65.7% | 47.4% | 76.4% | 4.5 ms | 4.7 ms |
| MobileNetV3 Large + OCR | 85.8% | 69.5% | 93.9% | 41.2 ms | 71.6 ms |
| MobileCLIP-S0 | 82.8% | 78.1% | 95.9% | 59.1 ms | 62.0 ms |
| MobileCLIP-S0 + OCR | 89.9% | 77.8% | 96.2% | 96.1 ms | 126.4 ms |
| DINOv2 Small (224 px) | 67.5% | 39.7% | 67.6% | 15.8 ms | 16.4 ms |
| DINOv2 Small (224 px) + OCR | 84.6% | 65.7% | 91.8% | 52.6 ms | 82.9 ms |
| DINOv2 Small (518 px) | 83.4% | 51.2% | 78.1% | 102.3 ms | 109.3 ms |
| DINOv2 Small (518 px) + OCR | 91.7% | 69.4% | 93.2% | 139.8 ms | 166.9 ms |

MobileCLIP-S0 gave the most correct first choices across 31 products. Adding OCR corrected 39 mistakes but changed 41 correct answers to wrong ones. Test it separately for ambiguous labels. The OCR runs compared text read from the query and reference photos with RapidOCR, weighting image similarity at 75% and text similarity at 25%. With no shared three-character sequences, the matcher used the image alone.

**Timing scope.** Warm, single-image CPU measurements on an Apple M5 Pro Mac include JPEG loading, preprocessing and encoding. OCR rows estimate combined time by adding the separately measured OCR duration for each photo. Runtimes and thread counts differed and some jobs overlapped. The measurements exclude camera capture, hand detection, ranking, network and packing logic. They cannot predict phone performance or drop-to-beep time.

## Reference views

The [104 augmentation configurations](mobileclip-augmentation-2026-12-19.csv) use the [MobileCLIP-S0 image encoder](https://huggingface.co/apple/mobileclip_s0_timm) without OCR or fine-tuning. Only the reference photos change. Each query reuses its original 256 × 256 center-crop embedding.

| Group | Four extra views per photo |
|---|---|
| Rotation | Rotate by −30°, −15°, +15° and +30°. |
| Shift | Move the crop left, right, up or down by 10% of the source dimension. |
| Zoom | Center crops spanning 40%, 50%, 75% and 90% of each dimension. |
| Perspective | Apply a projective warp in each direction on the two axes. |
| Appearance | Reduce exposure, increase exposure, warm the colors or apply blur. |

Keep the original 60% view in every run. The [team plan's before-and-after table](../../README.md#catalog-augmentation-benchmark) compares `none,orig` with `all,max`. The latter keeps 21 vectors per photo and scores a product by the maximum cosine similarity across its views. The `pool` alternative normalizes the mean vector per source photo. With five in-store photos, pooling reached 97.1% top three versus 97.4% keeping views separately.

**Which views to take forward.** On validation, maximize top-three hits, then first choices, then prefer fewer stored vectors and fewer generated views. All 20 variations won for the in-store galleries. For the clean catalog, four zoom levels won and reached 768/781 (98.3%) top three on test. The 776/781 (99.4%) result for all variations is an exploratory comparison. We have no evidence yet that a merchant's own photo will perform like a curated catalog image.

## Test design and false matches

We used the packaged products in the [Grocery Store Dataset](https://github.com/marcusklasson/GroceryStoreDataset/tree/fc80ba90f803d79d0383df52c5a4ac5de99ff6fc/dataset) by Klasson, Zhang and Kjellström. Training photos in dataset order supply the midpoint, then both ends, then both quarter points. The `catalog` rows instead use one separate product image per class. The 100 validation photos cover 20 products. The 781 test photos include shelves and handheld items. None of these runs tested neck-mounted footage or bag entry.

Top 1 and top 3 count known products before any cutoff. All 781 photos are known in the 31-product run. The six-product run keeps two Bravo juices, Arla medium-fat milk, Oatly oat milk and two Yoggi yoghurts. It has 169 known and 612 unfamiliar test photos.

For each setting, we chose cutoffs for the similarity score and lead over the runner-up that maximized correct acceptances with zero mistakes on validation. Applying those cutoffs to the clean photo plus 20 variations gave the following test counts.

| Catalog | Correct accepts | Wrong known product | Unfamiliar accepted as known | Sent for review |
|---|---:|---:|---:|---:|
| 31 products | 443 | 5 | No unfamiliar items tested | 333 |
| 6 products | 66 | 3 | 22 | 690 |

In the six-product run, the shortlist contained the correct item for **all 169 known photos**, yet the cutoffs still allowed 25 wrong matches. Keep uncertain cases in the [existing package check and confirmation flow](../../README.md#off-catalog-items-p0).
