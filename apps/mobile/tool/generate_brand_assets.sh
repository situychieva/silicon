#!/usr/bin/env bash
set -euo pipefail

# Regenerates the iOS AppIcon and LaunchImage, and the Android launcher &
# adaptive foreground icons, from the master artwork in assets/branding/.
# The artwork follows the website (packcheck-blush.vercel.app): the icon is
# the PackCheck takeout-bag mascot holding fries and a checked receipt on paper
# yellow, and the launch screens show the mark alone. assets/images/app_icon.png
# is the in-app copy of the icon (PackLogoBadge).
# Requires: rsvg-convert (librsvg) and python3 with Pillow (PIL).

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BRAND_DIR="$ROOT/assets/branding"
IOS_ICON_DIR="$ROOT/ios/Runner/Assets.xcassets/AppIcon.appiconset"
IOS_LAUNCH_DIR="$ROOT/ios/Runner/Assets.xcassets/LaunchImage.imageset"
ANDROID_RES="$ROOT/android/app/src/main/res"

ICON_ART="$BRAND_DIR/packcheck_app_icon_artwork.png"
MARK_SVG="$BRAND_DIR/packcheck_mark.svg"

# Website paper yellow (--paper); keep in sync with PackColors.paper.
PAPER="#FFE483"

if ! command -v rsvg-convert >/dev/null 2>&1; then
  echo "error: rsvg-convert is required (brew install librsvg)" >&2
  exit 1
fi

render_icon_opaque() {
  local art="$1"
  local size="$2"
  local fill_ratio="$3"
  local out="$4"
  python3 - "$art" "$size" "$fill_ratio" "$PAPER" "$out" <<'PY'
import sys
from PIL import Image

art_path, size, fill_ratio, bg_hex, out_path = (
    sys.argv[1],
    int(sys.argv[2]),
    float(sys.argv[3]),
    sys.argv[4].lstrip("#"),
    sys.argv[5],
)
bg_rgb = tuple(int(bg_hex[i : i + 2], 16) for i in (0, 2, 4))

# Compose on a full-res 1024px canvas first for crisp optical anti-aliasing.
work = 1024
canvas = Image.new("RGBA", (work, work), (*bg_rgb, 255))
art = Image.open(art_path).convert("RGBA")
inner = round(work * fill_ratio)
art_scaled = art.resize((inner, inner), Image.Resampling.LANCZOS)
offset = (work - inner) // 2
canvas.alpha_composite(art_scaled, (offset, offset))
out = canvas.convert("RGB")
if size != work:
    out = out.resize((size, size), Image.Resampling.LANCZOS)
out.save(out_path, format="PNG", optimize=True)
PY
}

render_icon_adaptive_fg() {
  local art="$1"
  local size="$2"
  local fill_ratio="$3"
  local out="$4"
  python3 - "$art" "$size" "$fill_ratio" "$out" <<'PY'
import sys
from PIL import Image

art_path, size, fill_ratio, out_path = (
    sys.argv[1],
    int(sys.argv[2]),
    float(sys.argv[3]),
    sys.argv[4],
)
art = Image.open(art_path).convert("RGBA")
# Preserve uniform ink RGB (20, 20, 20) while resampling alpha cleanly.
inner = max(1, round(size * fill_ratio))
alpha = art.getchannel("A").resize((inner, inner), Image.Resampling.LANCZOS)
fg = Image.new("RGBA", (size, size), (20, 20, 20, 0))
offset = (size - inner) // 2
ink_tile = Image.new("RGBA", (inner, inner), (20, 20, 20, 255))
ink_tile.putalpha(alpha)
fg.paste(ink_tile, (offset, offset))
fg.save(out_path, format="PNG", optimize=True)
PY
}

render_transparent_svg() {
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
  render_icon_opaque "$ICON_ART" "$size" 0.83 "$IOS_ICON_DIR/$name"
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
  render_icon_opaque "$ICON_ART" "$legacy_size" 0.83 "$dir/ic_launcher.png"
  # 51% of the 108dp adaptive canvas keeps corners (fries, star, sneakers)
  # comfortably inside Android's 72dp circular mask without clipping.
  render_icon_adaptive_fg "$ICON_ART" "$adaptive_size" 0.51 "$dir/ic_launcher_foreground.png"
done

echo "Generating in-app icon copy..."
render_icon_opaque "$ICON_ART" 512 0.83 "$ROOT/assets/images/app_icon.png"

echo "Generating iOS launch mark (56pt)..."
render_transparent_svg "$MARK_SVG" 56 "$IOS_LAUNCH_DIR/LaunchImage.png"
render_transparent_svg "$MARK_SVG" 112 "$IOS_LAUNCH_DIR/LaunchImage@2x.png"
render_transparent_svg "$MARK_SVG" 168 "$IOS_LAUNCH_DIR/LaunchImage@3x.png"

echo "Done."
