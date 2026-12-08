#!/bin/sh
# Render the icon sources into the files the app and the README need.
#
#   AppIcon.iconset/  every size of the flat icon (16 to 1024 px)
#   Stowaway.icns     the same, packed; used on macOS 14 and 15
#   logo-256.png      for the README
#   preview.png       the layered icon in all six macOS appearances, as
#                     macOS 27 draws them (needs Xcode's Icon Composer)
#
# The layered Stowaway.icon itself is compiled by scripts/bundle-app.sh.
# Needs rsvg-convert (brew install librsvg) and iconutil (ships with macOS).
set -eu
cd "$(dirname "$0")"

python3 make-icon.py

rm -rf AppIcon.iconset
mkdir AppIcon.iconset
for size in 16 32 128 256 512; do
    rsvg-convert -w "$size" -h "$size" icon.svg -o "AppIcon.iconset/icon_${size}x${size}.png"
    rsvg-convert -w $((size * 2)) -h $((size * 2)) icon.svg -o "AppIcon.iconset/icon_${size}x${size}@2x.png"
done
iconutil -c icns AppIcon.iconset -o Stowaway.icns

rsvg-convert -w 256 -h 256 icon.svg -o logo-256.png

ictool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
if [ -x "$ictool" ]; then
    tmp="$(mktemp -d)"
    for look in Default Dark ClearLight ClearDark TintedLight TintedDark; do
        "$ictool" Stowaway.icon --export-image --output-file "$tmp/$look.png" --platform macOS \
            --rendition "$look" --width 256 --height 256 --scale 1 --design-generation 27 \
            --tint-color 0.6 --tint-strength 0.75 >/dev/null
    done
    python3 - "$tmp" <<'PY'
import base64, sys
from pathlib import Path
tmp = Path(sys.argv[1])
looks = [("Default", "#E8E8EC"), ("Dark", "#2A2A2E"), ("ClearLight", "#B9C6D8"),
         ("ClearDark", "#3A4A5E"), ("TintedLight", "#E8E8EC"), ("TintedDark", "#2A2A2E")]
cells = "".join(
    f'<rect x="{i * 280}" width="280" height="300" fill="{bg}"/>'
    f'<image x="{i * 280 + 12}" y="12" width="256" height="256" '
    f'href="data:image/png;base64,{base64.b64encode((tmp / f"{name}.png").read_bytes()).decode()}"/>'
    f'<text x="{i * 280 + 140}" y="290" font-family="Helvetica" font-size="16" text-anchor="middle" fill="#888">{name}</text>'
    for i, (name, bg) in enumerate(looks)
)
(tmp / "preview.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="1680" height="300">{cells}</svg>')
PY
    rsvg-convert "$tmp/preview.svg" -o preview.png
    rm -rf "$tmp"
else
    echo "note: Icon Composer not found; skipped preview.png"
fi
echo "rendered Stowaway.icns, logo-256.png and preview.png"
