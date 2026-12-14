#!/bin/bash
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")" && pwd)"
exec "$PROJECT/scripts/install.sh" "$@"
