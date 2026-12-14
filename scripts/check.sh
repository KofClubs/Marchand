#!/bin/bash
# Run repository checks without installing the app or launching its agent.
set -euo pipefail
source "$(dirname "$0")/paths.sh"
cd "$PROJECT"

# List only filenames so a failed check cannot echo a location into the build log.
if LC_ALL=C grep -rlE '[^[:print:][:space:]]' \
  .gitignore .swift-format Package.swift README.md *.command Sources Tests scripts; then
  printf 'Use ASCII text in project files.\n' >&2
  exit 1
fi
if LC_ALL=C grep -Eq -- '--(latitude|longitude)[=[:space:]]+[-+]?[0-9.]' README.md; then
  printf 'Omit literal coordinates from README examples.\n' >&2
  exit 1
fi

for file in *.command scripts/*.sh; do
  /bin/bash -n "$file"
done
/usr/bin/xcrun swift-format lint --configuration .swift-format --strict -r Package.swift Sources Tests scripts
swift_package test
/usr/bin/xcrun swiftc -typecheck -parse-as-library \
  Sources/WallpaperCore/GoldenGateInventory.swift scripts/check-assets.swift
/usr/bin/xcrun swiftc -typecheck scripts/apply-icon.swift
/usr/bin/xcrun swiftc -typecheck -parse-as-library scripts/check-silent-start.swift

"$PROJECT/scripts/build.sh"
/usr/bin/plutil -lint "$PAYLOAD/Contents/Info.plist"
cli="$PAYLOAD/Contents/MacOS/marchand"
"$cli" --help >/dev/null

# Compare the first-install helper with the packaged CLI in an empty home directory.
(
  test_home="$(mktemp -d "$BUILD/tmp/inventory.XXXXXX")"
  trap 'rmdir "$test_home"' EXIT
  export HOME="$test_home" CFFIXED_USER_HOME="$test_home"
  expected="$("$cli" assets)"
  actual="$("$PROJECT/Status.command")"
  if [[ "$actual" != "$expected" || "$actual" != "Golden Gate 0/4"* ]]; then
    printf 'The first-install inventory and the packaged CLI must both report zero videos.\n' >&2
    exit 1
  fi
)
