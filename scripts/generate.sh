#!/usr/bin/env bash
# Generates AlUmmahNow.xcodeproj for one brand: AUN_BRAND (default: `default`, Al Ummah Now). Extra arguments go to
# xcodegen. The project is not committed, so it stays that brand's until the next run.
set -euo pipefail
cd "$(dirname "$0")/.."
export AUN_BRAND="${AUN_BRAND:-default}"
if [[ ! -f "brands/$AUN_BRAND/apple.json" ]]; then
  echo "No brand '$AUN_BRAND': brands/$AUN_BRAND/apple.json is missing (docs/BRANDS.md)" >&2
  exit 2
fi
python3 scripts/brands.py generate --check
xcodegen generate "$@"
