#!/bin/sh
# Feed the iOS simulator the local clip used in replay_packages.dart.
set -eu
usage() {
  echo 'Usage: tool/replay_bag.sh /path/to/IMG_0824.MOV <ios-simulator-id> [--second] [--stream]' >&2
  exit 2
}
[ "$#" -ge 2 ] || usage
video=$1
device=$2
shift 2
second=false
stream=false
for flag in "$@"; do
  case "$flag" in
    --second) second=true ;;
    --stream) stream=true ;;
    *) usage ;;
  esac
done
cd "$(dirname "$0")/.."
mkdir -p ../../.context/tmp
frames=$(mktemp -d "$(cd ../../.context/tmp && pwd)/bag.XXXXXXXX")
trap 'rm -rf "$frames"' EXIT
ffmpeg -v error -i "$video" -vf 'fps=10,scale=720:1280' -pix_fmt bgra -f rawvideo "$frames/camera.bgra"
shots='4.8 9.8 15.1 20.6 24.7 27.8'
if [ "$second" = true ]; then
  shots='4.5 9.5 15.5 20.4 24.9 27.6'
fi
for t in $shots; do
  ffmpeg -v error -ss "$t" -i "$video" -frames:v 1 -q:v 2 "$frames/$t.jpg"
done
flutter test integration_test/bag_replay_test.dart -d "$device" \
  --dart-define=BAG_FRAMES="$frames" --dart-define=SECOND_GALLERY="$second" \
  --dart-define=CAMERA_STREAM="$stream"
