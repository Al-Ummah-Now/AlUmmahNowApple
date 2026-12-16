#!/usr/bin/env bash
# Give ViewerTV builds, tests and screenshots the same SDK, including on an older runner image.
set -euo pipefail
if [[ -d /Applications/Xcode_27.2.app ]]; then
  echo 'XCODE_VERSION=27.2' >> "${GITHUB_ENV:?}"
else
  echo "Using the workflow's Xcode ${XCODE_VERSION:?} for ViewerTV"
fi
