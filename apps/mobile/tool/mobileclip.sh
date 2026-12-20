#!/bin/sh
# Research only. See https://huggingface.co/apple/MobileCLIP-S0/blob/main/LICENSE
# Stage the model for a single Flutter invocation, never for ordinary builds.
set -eu
cd "$(dirname "$0")/.."
case "${1:-}" in
  run|test|build|drive) ;;
  *) echo 'Usage: tool/mobileclip.sh run|test|build|drive [flutter arguments...]' >&2; exit 2 ;;
esac
cache=../../.context/tmp/mobileclip
mkdir -p "$cache"
model=mobileclip_s0_17d3c037.onnx
fetch() {
  if [ ! -f "$cache/$1" ] || [ "$(shasum -a 256 "$cache/$1" | cut -d' ' -f1)" != "$2" ]; then
    curl -fL --retry 3 -o "$cache/$1.part" "$3"
    if [ "$(shasum -a 256 "$cache/$1.part" | cut -d' ' -f1)" != "$2" ]; then
      rm -f "$cache/$1.part"
      echo "SHA-256 mismatch for $1" >&2
      exit 1
    fi
    mv "$cache/$1.part" "$cache/$1"
  fi
}
fetch LICENSE d8f5d9dfbdb60dc81b8f1720421699e7811070f0b46f6668f90253d5ac8c0b20 \
  https://huggingface.co/apple/MobileCLIP-S0/resolve/71aa3e13dda93115871afbd017336535ba29886c/LICENSE
fetch "$model" 17d3c037b1d488c10c50e09f6009ea5a198caef4e0e8f4ea5617b7cb2d067ac0 \
  https://huggingface.co/Xenova/mobileclip_s0/resolve/757d59c9c6870a76a4b0306f05f5061bca15c39f/onnx/vision_model.onnx

assets=assets/models
for file in "$model" LICENSE NOTICE; do
  if [ -e "$assets/$file" ]; then
    echo "Already staged: $assets/$file. Finish the other research build first." >&2
    exit 1
  fi
done
trap 'rm -f "$assets/$model" "$assets/LICENSE" "$assets/NOTICE"' EXIT
cp "$cache/LICENSE" "$assets/LICENSE"
cat > "$assets/NOTICE" <<'END'
Apple Machine Learning Research Model is licensed under the Apple Machine Learning Research Model License Agreement.
MobileCLIP-S0 image encoder, converted to ONNX by Xenova (https://huggingface.co/Xenova/mobileclip_s0).
END
cp "$cache/$model" "$assets/$model"
flutter "$@" --dart-define=MOBILECLIP=true
