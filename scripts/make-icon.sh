#!/bin/bash
# Generates the Murmur app icon (gradient squircle + waveform) into
# Apps/MurmurMac/Resources/AppIcon.icns. Requires ImageMagick + iconutil.
# Re-run to regenerate; the .icns is committed so a clean clone builds without
# ImageMagick.
set -euo pipefail

OUT_DIR="Apps/MurmurMac/Resources"
ICONSET="$(mktemp -d)/AppIcon.iconset"
BASE="$(mktemp -d)/base.png"
mkdir -p "$OUT_DIR" "$ICONSET"

if ! command -v magick >/dev/null 2>&1; then
    echo "error: ImageMagick (magick) not found. brew install imagemagick" >&2
    exit 1
fi

SIZE=1024
RADIUS=230

# Waveform bars (fraction of max half-height), centered.
HEIGHTS=(0.34 0.60 0.84 1.0 0.74 0.48 0.38)
BAR_W=70
GAP=46
MAX_H=300
COUNT=${#HEIGHTS[@]}
TOTAL_W=$(( COUNT * BAR_W + (COUNT - 1) * GAP ))
START_X=$(( (SIZE - TOTAL_W) / 2 ))
CENTER_Y=$(( SIZE / 2 ))

DRAW="fill white stroke none"
for i in "${!HEIGHTS[@]}"; do
    x0=$(( START_X + i * (BAR_W + GAP) ))
    x1=$(( x0 + BAR_W ))
    h=$(printf "%.0f" "$(echo "${HEIGHTS[$i]} * $MAX_H" | bc -l)")
    y0=$(( CENTER_Y - h ))
    y1=$(( CENTER_Y + h ))
    DRAW="$DRAW roundrectangle $x0,$y0,$x1,$y1,35,35"
done

# Diagonal brand gradient (oversized so rotation fully covers, then center
# cropped), masked to a rounded squircle, with the waveform drawn on top.
BIG=1500
magick -size ${BIG}x${BIG} gradient:'#7E5BF2'-'#E45AC9' \
    -rotate 25 -gravity center -extent ${SIZE}x${SIZE} \
    \( -size ${SIZE}x${SIZE} xc:none -draw "roundrectangle 0,0,$((SIZE-1)),$((SIZE-1)),$RADIUS,$RADIUS" \) \
    -compose DstIn -composite \
    -draw "$DRAW" \
    "$BASE"

for spec in "16 16x16" "32 16x16@2x" "32 32x32" "64 32x32@2x" \
            "128 128x128" "256 128x128@2x" "256 256x256" "512 256x256@2x" \
            "512 512x512" "1024 512x512@2x"; do
    px="${spec%% *}"; name="${spec##* }"
    sips -z "$px" "$px" "$BASE" --out "$ICONSET/icon_${name}.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$OUT_DIR/AppIcon.icns"
echo "Wrote $OUT_DIR/AppIcon.icns"
