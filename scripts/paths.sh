#!/bin/bash
# Shared by the build, maintenance, and status commands.
export LC_ALL=en_US.UTF-8
PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
BUILD="$PROJECT/.build"
PAYLOAD="$BUILD/app-payload"
APP="$HOME/Applications/Marchand.app"
BIN="$APP/Contents/MacOS/marchand"
SUPPORT="$HOME/Library/Application Support/Marchand"

swift_package() {
  local command="$1"
  shift
  mkdir -p "$BUILD/cache" "$BUILD/config" "$BUILD/security" "$BUILD/ModuleCache.noindex" "$BUILD/tmp"
  export TMPDIR="$BUILD/tmp"
  export COPYFILE_DISABLE=1
  export CLANG_MODULE_CACHE_PATH="$BUILD/ModuleCache.noindex"
  export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
  /usr/bin/xcrun swift "$command" --quiet --package-path "$PROJECT" --scratch-path "$BUILD" \
    --cache-path "$BUILD/cache" --config-path "$BUILD/config" --security-path "$BUILD/security" "$@"
}
