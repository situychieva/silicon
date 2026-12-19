#!/bin/sh
# Downloads the MobileCLIP-S0 image encoder into assets/models so builds work
# offline. Keep the URL and hash in sync with `mobileClipS0` in
# lib/features/local_matching/data/model_store.dart.
set -eu
cd "$(dirname "$0")/.."
url="https://huggingface.co/Xenova/mobileclip_s0/resolve/757d59c9c6870a76a4b0306f05f5061bca15c39f/onnx/vision_model.onnx"
sha="17d3c037b1d488c10c50e09f6009ea5a198caef4e0e8f4ea5617b7cb2d067ac0"
out="assets/models/mobileclip_s0_vision_fp32.onnx"
if [ -f "$out" ] && [ "$(shasum -a 256 "$out" | cut -d' ' -f1)" = "$sha" ]; then
  echo "Model already present: $out"
  exit 0
fi
curl -fL --retry 3 -o "$out.part" "$url"
actual="$(shasum -a 256 "$out.part" | cut -d' ' -f1)"
if [ "$actual" != "$sha" ]; then
  rm -f "$out.part"
  echo "SHA-256 mismatch: $actual" >&2
  exit 1
fi
mv "$out.part" "$out"
echo "Saved $out"
