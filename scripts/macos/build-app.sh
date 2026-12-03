#!/usr/bin/env bash
# Assemble "Path of Building.app" and a .dmg for Apple Silicon macOS.
#
# Usage: build-app.sh <simplegraphic-install-dir> [output-dir]
#   (or SG_INSTALL=... and OUT_DIR=... in the environment)
#
# <simplegraphic-install-dir> is the output of `cmake --install` of the
# SimpleGraphic macOS build (or the extracted SimpleGraphic-arm64-osx.tar):
# `pob`, *.dylib and *.so. See scripts/macos/README.md for the bundle layout.
set -euo pipefail

SG_INSTALL="${1:-${SG_INSTALL:-}}"
OUT_DIR="${2:-${OUT_DIR:-build/macos}}"
[ -n "$SG_INSTALL" ] || { echo "usage: $0 <simplegraphic-install-dir> [output-dir]" >&2; exit 2; }
[ -x "$SG_INSTALL/pob" ] || { echo "error: $SG_INSTALL/pob not found" >&2; exit 1; }

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# Only git-tracked files are bundled, so a development checkout's user data
# (Settings.xml, Builds/, *.bin caches, logs) can never end up in the app.
git -C "$REPO" rev-parse --is-inside-work-tree > /dev/null 2>&1 \
	|| { echo "error: $REPO is not a git checkout; cannot select the files to bundle" >&2; exit 1; }
SG_INSTALL="$(cd "$SG_INSTALL" && pwd)"
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

VERSION="$(sed -n '/<Version number="/{s/.*<Version number="\([^"]*\)".*/\1/p;q;}' "$REPO/manifest.xml")"
[ -n "$VERSION" ] || { echo "error: no version in manifest.xml" >&2; exit 1; }

ICONSET="$OUT_DIR/AppIcon.iconset"
STAGING="$OUT_DIR/dmg-staging"
trap 'rm -rf "$ICONSET" "$STAGING"' EXIT

APP="$OUT_DIR/Path of Building.app"
DMG="$OUT_DIR/PathOfBuilding-$VERSION-arm64.dmg"
rm -rf "$APP" "$DMG" "$ICONSET" "$STAGING"
MACOS="$APP/Contents/MacOS"
RES="$APP/Contents/Resources"
mkdir -p "$MACOS" "$RES/src" "$RES/runtime"

# Launcher, shared libraries (symlinks preserved) and Lua C modules.
cp -a "$SG_INSTALL/pob" "$MACOS/"
cp -a "$SG_INSTALL"/*.dylib "$SG_INSTALL"/*.so "$MACOS/"

# Script directory, pure Lua libraries and fonts, tracked files only. The
# launcher finds Contents/Resources/src/Launch.lua and adds
# <scriptDir>/../runtime/lua to LUA_PATH. src/Export holds the data export
# tooling and is not used at runtime.
git -C "$REPO" ls-files -z -- src runtime/lua runtime/SimpleGraphic/Fonts ':(exclude)src/Export' \
	| rsync -a --from0 --files-from=- "$REPO/" "$RES/"
cp "$REPO/changelog.txt" "$REPO/help.txt" "$RES/src/"
cp "$REPO/LICENSE.md" "$RES/"

# SimpleGraphic resolves fonts relative to the directory of the executable.
# The real files live in Resources; MacOS/ only holds a relative symlink.
mv "$RES/runtime/SimpleGraphic" "$RES/SimpleGraphic"
ln -s ../Resources/SimpleGraphic "$MACOS/SimpleGraphic"

# An (empty) installed.cfg makes PoB keep user data in
# ~/Library/Application Support/Path of Building instead of the bundle.
: > "$RES/src/installed.cfg"

# Bundled manifest: branch/platform on <Version> turn dev mode off.
sed 's|\(<Version number="[^"]*"\)[^>]*>|\1 branch="master" platform="macos" />|' \
	"$REPO/manifest.xml" > "$RES/src/manifest.xml"
grep -q 'platform="macos"' "$RES/src/manifest.xml" || { echo "error: failed to patch manifest.xml" >&2; exit 1; }

# Icon: AppIcon.png (256x256, extracted from the Windows executable) -> icns.
mkdir -p "$ICONSET"
for spec in 16:icon_16x16 32:icon_16x16@2x 32:icon_32x32 64:icon_32x32@2x \
	128:icon_128x128 256:icon_128x128@2x 256:icon_256x256; do
	sips -z "${spec%%:*}" "${spec%%:*}" "$REPO/scripts/macos/AppIcon.png" \
		--out "$ICONSET/${spec#*:}.png" > /dev/null
done
iconutil -c icns "$ICONSET" -o "$RES/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>pob</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>community.pathofbuilding.pob</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Path of Building</string>
	<key>CFBundleDisplayName</key>
	<string>Path of Building</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>$VERSION</string>
	<key>LSMinimumSystemVersion</key>
	<string>12.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"

# Ad-hoc sign (arm64 binaries must be signed to run) and verify.
# Sign inside-out: nested code first, then the bundle (no --deep).
find "$MACOS" -type f \( -name '*.dylib' -o -name '*.so' \) -exec codesign --force -s - {} +
codesign --force -s - "$APP"
codesign --verify --deep --strict -v "$APP"

# Disk image with an /Applications shortcut for drag-and-drop installation.
mkdir -p "$STAGING"
# -c clones on APFS; fall back to a plain copy elsewhere.
cp -ac "$APP" "$STAGING/" 2>/dev/null || cp -a "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "Path of Building" -srcfolder "$STAGING" -ov -format ULFO "$DMG"
echo "Built: $APP"
echo "Built: $DMG"
