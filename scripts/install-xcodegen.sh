#!/usr/bin/env bash
set -euo pipefail

version=${XCODEGEN_VERSION:?Set XCODEGEN_VERSION to the pinned release}
case "$version" in
  2.45.3) checksum=0c90f4d28ca57335f9fa78cf5bf6dabfe20a232036dabe36de2eef79cb7c0878 ;;
  *) echo "No pinned XcodeGen checksum for $version" >&2; exit 1 ;;
esac

install_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/aun-xcodegen.XXXXXX")
archive="$install_dir/xcodegen.zip"
curl --fail --silent --show-error --location --retry 4 --retry-all-errors \
  --connect-timeout 15 --max-time 90 --retry-max-time 180 \
  --output "$archive" "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 -c -
unzip -q "$archive" -d "$install_dir"
"$install_dir/xcodegen/bin/xcodegen" --version
printf '%s\n' "$install_dir/xcodegen/bin" >> "${GITHUB_PATH:?Set GITHUB_PATH}"
