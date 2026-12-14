#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/paths.sh"
printf 'Building Marchand for release.\n'
swift_package build -c release

mkdir -p "$PAYLOAD/Contents/MacOS" "$PAYLOAD/Contents/Resources"
cp "$BUILD/release/marchand" "$PAYLOAD/Contents/MacOS/marchand"
# The app and Finder icons use the same portrait by Jean-Baptiste Mauzaisse.
# The original is in the public domain.
# https://commons.wikimedia.org/wiki/File:Jean-Baptiste_mauzaisse_schilderde_Louis-Joseph_marchand.gif
ICONSET="$BUILD/Marchand.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
    pixels=$((size * scale))
    /usr/bin/sips -z "$pixels" "$pixels" "$PROJECT/Resources/Marchand-icon.png" \
      --out "$ICONSET/icon_${size}x${size}${suffix}.png" >/dev/null
  done
done
/usr/bin/iconutil -c icns -o "$PAYLOAD/Contents/Resources/Marchand.icns" "$ICONSET"
cat > "$PAYLOAD/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.marchand</string>
  <key>CFBundleName</key><string>Marchand</string>
  <key>CFBundleDisplayName</key><string>Marchand</string>
  <key>CFBundleExecutable</key><string>marchand</string>
  <key>CFBundleIconFile</key><string>Marchand.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
  <key>LSUIElement</key><true/>
  <key>NSLocationUsageDescription</key><string>Marchand uses your location to calculate sunrise, sunset, and twilight on this Mac and update your wallpaper and screen saver. It saves only your last location for use after a restart.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Marchand uses Location Services to match your wallpaper and screen saver to local daylight. It calculates sunrise, sunset, and twilight on this Mac.</string>
</dict></plist>
PLIST
/usr/bin/xattr -cr "$PAYLOAD"
printf 'Built Marchand in %s.\n' "$PAYLOAD"
