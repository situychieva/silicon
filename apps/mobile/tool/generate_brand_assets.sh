#!/usr/bin/env bash
set -euo pipefail

# Regenerates the iOS AppIcon and LaunchImage, and the Android launcher &
# adaptive foreground icons, from the master SVGs in assets/branding/.
# The artwork follows the website (packcheck-blush.vercel.app): the icon is
# a takeout bag printed with the ink mark on paper yellow, and the launch
# screens show the mark alone. assets/images/app_icon.png is the in-app copy of
# the icon (PackLogoBadge).
# Requires: rsvg-convert (librsvg) and python3 with Pillow (PIL).

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BRAND_DIR="$ROOT/assets/branding"
IOS_ICON_DIR="$ROOT/ios/Runner/Assets.xcassets/AppIcon.appiconset"
IOS_LAUNCH_DIR="$ROOT/ios/Runner/Assets.xcassets/LaunchImage.imageset"
ANDROID_RES="$ROOT/android/app/src/main/res"

ICON_SVG="$BRAND_DIR/packcheck_app_icon.svg"
FG_SVG="$BRAND_DIR/packcheck_adaptive_foreground.svg"
MARK_SVG="$BRAND_DIR/packcheck_mark.svg"

# Website paper yellow (--paper); keep in sync with PackColors.paper.
PAPER="#FFE483"

if ! command -v rsvg-convert >/dev/null 2>&1; then
  echo "error: rsvg-convert is required (brew install librsvg)" >&2
  exit 1
fi

render_opaque_png() {
  local svg="$1"
  local size="$2"
  local out="$3"
  local tmp="${out}.tmp.png"
  rsvg-convert -w "$size" -h "$size" --background-color="$PAPER" "$svg" -o "$tmp"
  python3 - "$tmp" "$out" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
im.save(sys.argv[2], format="PNG", optimize=True)
PY
  rm -f "$tmp"
}

render_transparent_png() {
  local svg="$1"
  local size="$2"
  local out="$3"
  rsvg-convert -w "$size" -h "$size" "$svg" -o "$out"
}

echo "Generating iOS AppIcon set..."
IOS_SPECS=(
  "Icon-App-20x20@1x.png:20"
  "Icon-App-20x20@2x.png:40"
  "Icon-App-20x20@3x.png:60"
  "Icon-App-29x29@1x.png:29"
  "Icon-App-29x29@2x.png:58"
  "Icon-App-29x29@3x.png:87"
  "Icon-App-40x40@1x.png:40"
  "Icon-App-40x40@2x.png:80"
  "Icon-App-40x40@3x.png:120"
  "Icon-App-60x60@2x.png:120"
  "Icon-App-60x60@3x.png:180"
  "Icon-App-76x76@1x.png:76"
  "Icon-App-76x76@2x.png:152"
  "Icon-App-83.5x83.5@2x.png:167"
  "Icon-App-1024x1024@1x.png:1024"
)

for spec in "${IOS_SPECS[@]}"; do
  name="${spec%%:*}"
  size="${spec##*:}"
  render_opaque_png "$ICON_SVG" "$size" "$IOS_ICON_DIR/$name"
done

echo "Generating Android launcher & adaptive foreground icons..."
ANDROID_SPECS=(
  "mdpi:48:108"
  "hdpi:72:162"
  "xhdpi:96:216"
  "xxhdpi:144:324"
  "xxxhdpi:192:432"
)

for spec in "${ANDROID_SPECS[@]}"; do
  IFS=":" read -r density legacy_size adaptive_size <<< "$spec"
  dir="$ANDROID_RES/mipmap-$density"
  mkdir -p "$dir"
  render_opaque_png "$ICON_SVG" "$legacy_size" "$dir/ic_launcher.png"
  render_transparent_png "$FG_SVG" "$adaptive_size" "$dir/ic_launcher_foreground.png"
done

echo "Generating in-app icon copy..."
render_opaque_png "$ICON_SVG" 256 "$ROOT/assets/images/app_icon.png"

echo "Generating iOS launch mark (56pt)..."
render_transparent_png "$MARK_SVG" 56 "$IOS_LAUNCH_DIR/LaunchImage.png"
render_transparent_png "$MARK_SVG" 112 "$IOS_LAUNCH_DIR/LaunchImage@2x.png"
render_transparent_png "$MARK_SVG" 168 "$IOS_LAUNCH_DIR/LaunchImage@3x.png"

echo "Done."
