#!/bin/bash
# All Finder commands use the same local inventory and exit codes.
AERIAL_ROOT="$HOME/Library/Application Support/com.apple.wallpaper/aerials"

# Before the first install, compile only the inventory reader. Reuse it until
# its source changes. This keeps setup independent of the full app build.
asset_probe() {
  local reader="$PROJECT/Sources/WallpaperCore/GoldenGateInventory.swift"
  local entry="$PROJECT/scripts/check-assets.swift"
  local tool="$BUILD/tools/check-assets"
  if [[ ! -x "$tool" || "$reader" -nt "$tool" || "$entry" -nt "$tool" ]]; then
    mkdir -p "$BUILD/tools" "$BUILD/ModuleCache.noindex" "$BUILD/tmp"
    TMPDIR="$BUILD/tmp" /usr/bin/xcrun swiftc -parse-as-library \
      -module-cache-path "$BUILD/ModuleCache.noindex" "$reader" "$entry" -o "$tool" || return 1
  fi
  "$tool" "$1"
}

# Older installations may lack a command that the current scripts use.
supports_command() {
  [[ -x "$1" ]] && "$1" --help 2>/dev/null | /usr/bin/grep -qw -- "$2"
}

# A skipped check ends the Finder command quietly. Propagate actual errors.
run_check() {
  local result=0
  "$@" || result=$?
  if [[ "$result" == 3 ]]; then exit 0; fi
  return "$result"
}

require_complete_assets() {
  if supports_command "$BIN" check-assets; then
    run_check "$BIN" check-assets
    return
  fi

  # Avoid compiling the helper when there are too few videos of any kind.
  local file count=0
  for file in "$AERIAL_ROOT/videos"/*.mov; do
    [[ -f "$file" ]] || continue
    count=$((count + 1))
    if [[ "$count" == 4 ]]; then
      run_check asset_probe check-assets
      return
    fi
  done
  exit 0
}
