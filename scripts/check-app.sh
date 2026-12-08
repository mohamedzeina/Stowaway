#!/bin/sh
# Check build/Stowaway.app after scripts/bundle-app.sh: the things a
# broken bundle gets wrong without failing the build. CI runs it.
set -eu
cd "$(dirname "$0")/.."

app=build/Stowaway.app
plist="$app/Contents/Info.plist"
exe="$app/Contents/MacOS/Stowaway"
failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
pass() { echo "ok:   $1"; }

[ -d "$app" ] || { echo "FAIL: $app is missing; run scripts/bundle-app.sh first"; exit 1; }

plutil -lint -s "$plist" && pass "Info.plist is valid" || fail "Info.plist is not a valid property list"
read_key() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null || true; }

version="$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/StowawayCore/Stowaway.swift)"
[ "$(read_key CFBundleShortVersionString)" = "$version" ] \
    && pass "version is $version, as in Stowaway.swift" \
    || fail "CFBundleShortVersionString is '$(read_key CFBundleShortVersionString)', expected '$version'"
[ "$(read_key CFBundleIdentifier)" = "io.github.mohamedzeina.stowaway" ] \
    && pass "bundle identifier" || fail "bundle identifier is '$(read_key CFBundleIdentifier)'"
# A regular app with a Dock icon, not menu-bar-only like Steadio (SW-04).
[ -z "$(read_key LSUIElement)" ] && pass "has a Dock icon (no LSUIElement)" || fail "LSUIElement is set"

[ -x "$exe" ] && pass "executable is in place" || fail "$exe is missing or not executable"
[ "$(read_key CFBundleExecutable)" = "Stowaway" ] && pass "CFBundleExecutable matches" \
    || fail "CFBundleExecutable is '$(read_key CFBundleExecutable)'"

# The icon (SW-34): the flat one for macOS 14 and 15, the layered one for 26+.
[ "$(read_key CFBundleIconFile)" = "Stowaway" ] && [ -s "$app/Contents/Resources/Stowaway.icns" ] \
    && pass "flat icon (Stowaway.icns)" || fail "Stowaway.icns or CFBundleIconFile is missing"
[ "$(read_key CFBundleIconName)" = "Stowaway" ] && [ -s "$app/Contents/Resources/Assets.car" ] \
    && pass "layered icon (Assets.car)" || fail "Assets.car or CFBundleIconName is missing"

# Either layout: SwiftPM writes flat bundles on some builds, Contents/Resources on others.
core="$app/Contents/Resources/Stowaway_StowawayCore.bundle"
{ [ -s "$core/KnownItems.json" ] || [ -s "$core/Contents/Resources/KnownItems.json" ]; } \
    && pass "known-items list (StowawayCore resources)" || fail "Stowaway_StowawayCore.bundle/KnownItems.json is missing"

codesign --verify --strict "$app" 2>/dev/null && pass "signature verifies" || fail "codesign --verify failed"

minimum="$(read_key LSMinimumSystemVersion)"
build_version="$(vtool -show-build "$exe" 2>/dev/null)"
sdk="$(echo "$build_version" | awk '/ sdk /{print $2; exit}')"
minos="$(echo "$build_version" | awk '/ minos /{print $2; exit}')"
[ "$minos" = "$minimum" ] && pass "minimum macOS is $minimum in both the binary and Info.plist" \
    || fail "binary says minimum macOS $minos, Info.plist says $minimum"
case "$sdk" in
    1[0-9].*|2[0-5].*|"") fail "binary records SDK '$sdk': apps built against an SDK before 26 get the old look" ;;
    *) pass "binary records SDK $sdk" ;;
esac

if [ "$failures" -gt 0 ]; then echo "$failures check(s) failed"; exit 1; fi
echo "all checks passed"
