#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/paths.sh"
swift_package test "$@"
