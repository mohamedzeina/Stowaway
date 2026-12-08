#!/bin/sh
# Build Stowaway.app from the StowawayApp target.
#
#   scripts/bundle-app.sh            release build into build/Stowaway.app
#   scripts/bundle-app.sh debug      debug build
#
# UNIVERSAL=1 builds for both Apple silicon and Intel (for releases).
#
# The app is ad-hoc signed, like Steadio: no Developer ID or notarization,
# so people allow it once in Privacy & Security. scripts/check-app.sh
# checks the result.
set -eu
cd "$(dirname "$0")/.."

config="${1:-release}"
arch=""
if [ "${UNIVERSAL:-}" = 1 ]; then arch="--arch arm64 --arch x86_64"; fi
# $arch is unquoted on purpose: it's zero or four words.
swift build -c "$config" $arch --product StowawayApp
bin="$(swift build -c "$config" $arch --show-bin-path)"

version="$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/StowawayCore/Stowaway.swift)"
minimum="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' scripts/Info.plist)"
app=build/Stowaway.app
exe="$app/Contents/MacOS/Stowaway"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/StowawayApp" "$exe"
# SwiftPM records the deployment target as the SDK version too, and macOS
# gives apps built against an SDK older than 26 the old, pre-Liquid Glass
# look. Stamp in the SDK we really built with (a fact learned in Steadio).
sdk="$(xcrun --show-sdk-version)"
vtool -set-build-version macos "$minimum" "$sdk" -replace -output "$exe" "$exe"
cp Design/Stowaway.icns "$app/Contents/Resources/Stowaway.icns"
# StowawayCore's resources (the known-items list, SW-25). KnownItems looks
# for this bundle in Contents/Resources.
cp -R "$bin/Stowaway_StowawayCore.bundle" "$app/Contents/Resources/"
# The layered icon (macOS 26 and later draw it with Liquid Glass). actool
# also writes a Stowaway.icns, replacing the flat one copied above. It
# resolves relative paths oddly and exits 0 on errors (learned in Steadio),
# hence absolute paths and the check for Assets.car.
root="$(pwd)"
mkdir -p build
xcrun actool "$root/Design/Stowaway.icon" --compile "$root/$app/Contents/Resources" \
    --platform macosx --minimum-deployment-target "$minimum" --app-icon Stowaway \
    --output-partial-info-plist "$root/build/icon-partial.plist" >build/actool.log 2>&1 || true
if [ ! -f "$app/Contents/Resources/Assets.car" ]; then
    echo "note: couldn't compile Design/Stowaway.icon (see build/actool.log); using the flat icon"
fi
sed "s/__VERSION__/$version/g" scripts/Info.plist > "$app/Contents/Info.plist"
codesign --force --sign - "$app"

echo "built $app ($version, $config)"
