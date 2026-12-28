#!/bin/bash
set -euo pipefail
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir "$root/sessions" "$root/projects"
TBT_TEST_ROOT="$root" CODEX_HOME="$root" CLAUDE_CONFIG_DIR="$root" TBT_CACHE="$root/cache" \
    TBT_PROVIDER_LOGS="$root/provider" TBT_SPEED_METADATA=off TBT_RESET_FEED=off TBT_CODEX=off TBT_AGY=off \
    "${1:-./build/check-live}"
