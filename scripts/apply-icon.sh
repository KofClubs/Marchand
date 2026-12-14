#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/paths.sh"
ICON_TOOLS="$BUILD/icon-tools"
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")" == local.marchand ]]
/usr/bin/codesign --verify --strict=symlinks "$APP"
IDENTITY_BEFORE="$(/usr/bin/codesign -d -r - "$APP" 2>/dev/null)"
mkdir -p "$ICON_TOOLS/ModuleCache.noindex" "$ICON_TOOLS/tmp"
export TMPDIR="$ICON_TOOLS/tmp"
if [[ ! -x "$ICON_TOOLS/apply-icon" || "$PROJECT/scripts/apply-icon.swift" -nt "$ICON_TOOLS/apply-icon" ]]; then
  /usr/bin/xcrun swiftc -module-cache-path "$ICON_TOOLS/ModuleCache.noindex" \
    "$PROJECT/scripts/apply-icon.swift" -o "$ICON_TOOLS/apply-icon"
fi
"$ICON_TOOLS/apply-icon" "$APP" "$PROJECT/Resources/Marchand-icon.png"
/usr/bin/codesign --verify --strict=symlinks "$APP"
[[ "$(/usr/bin/codesign -d -r - "$APP" 2>/dev/null)" == "$IDENTITY_BEFORE" ]] || {
  printf 'The signing identity changed while updating the Finder icon.\n' >&2
  exit 1
}
