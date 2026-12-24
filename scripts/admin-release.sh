#!/usr/bin/env bash
# Admin app releases, run only by .github/workflows/admin-release.yml: scripts/admin-release.sh ios|mac <config>
#   <config> is Release (production) or QA.
# The Admin app is internal (wiki AUN-ADMIN-NATIVE, AD10): TestFlight internal testing only. Nothing is written for
# download: no GitHub release, no workflow artifact, no .dmg (the repo is public).
# With the owner's App Store Connect key (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8) and APPLE_TEAM_ID it archives unsigned,
# ad hoc signs the archive with the app's entitlements (scripts/adhoc_sign_archive.py), and the export signs it with
# cloud-managed distribution signing and uploads to App Store Connect. Nothing is signed for development: on a fresh
# runner that made a new development certificate every build (scripts/release.sh). Without them it builds an unsigned archive and
# throws it away, so the pipeline is proven before the credentials exist.
set -euo pipefail
cd "$(dirname "$0")/.."

PLATFORM="${1:?ios|mac}"
CONFIG="${2:?Release|QA}"
DERIVED="${AUN_DERIVED_DATA:-build/DerivedData}"
WORK="${RUNNER_TEMP:-$(mktemp -d)}/aun-admin-$PLATFORM-$CONFIG"
rm -rf "$WORK" && mkdir -p "$WORK"
trap 'rm -rf "$WORK"' EXIT

SIGNED=0
AUTH=()
if [[ -n "${ASC_KEY_P8:-}" && -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" && -n "${APPLE_TEAM_ID:-}" ]]; then
  SIGNED=1
  printf '%s' "$ASC_KEY_P8" > "$WORK/AuthKey.p8"
  AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$WORK/AuthKey.p8"
        -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi

VERSION="${AUN_VERSION:-0.1.0}"
BUILD="${AUN_BUILD_NUMBER:-1}"
COMMON=(-workspace AlUmmahNow.xcworkspace -derivedDataPath "$DERIVED" -configuration "$CONFIG"
        -skipPackagePluginValidation -skipMacroValidation
        MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD")

case "$PLATFORM" in
  ios) SCHEME=AdminIOS; DEST="generic/platform=iOS" ;;
  mac) SCHEME=AdminMac; DEST="generic/platform=macOS" ;;
  *) echo "usage: $0 ios|mac Release|QA" >&2; exit 2 ;;
esac
ARCHIVE="$WORK/$SCHEME.xcarchive"

# TestFlight's internal testers only: never offered to external ones, never sent to review.
EXPORT_EXTRA="
  <key>testFlightInternalTestingOnly</key><true/>"
source scripts/release-export.sh

# Production keeps the review queue alone until the whole app has been tried against QA (AdminBootstrap.isWhole), and its
# widgets with it: the repository variable ADMIN_WIDGETS = "on" adds them there, "off" leaves them out everywhere.
no_widgets_because() {
  if [[ "${AUN_ADMIN_WIDGETS:-}" == off ]]; then
    echo "the repository variable ADMIN_WIDGETS is off"
  elif [[ "$CONFIG" == Release && "${AUN_ADMIN_WIDGETS:-}" != on ]]; then
    echo "production has no widgets until the repository variable ADMIN_WIDGETS is on"
  fi
}

if [[ $SIGNED == 1 ]]; then
  ARCHIVE_ARGS=("${COMMON[@]}" -scheme "$SCHEME" -destination "$DEST" DEVELOPMENT_TEAM="$APPLE_TEAM_ID")
  [[ $PLATFORM == mac ]] && ARCHIVE_ARGS+=(ENABLE_HARDENED_RUNTIME=YES)
  xcodebuild archive "${ARCHIVE_ARGS[@]}" -archivePath "$ARCHIVE" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
  python3 scripts/adhoc_sign_archive.py "$ARCHIVE" "${ARCHIVE_ARGS[@]}"
  settle_widgets "$(no_widgets_because)"
  export_options app-store-connect upload
  export_archive
  echo "uploaded $SCHEME $VERSION ($BUILD) $CONFIG to TestFlight (internal only)"
else
  xcodebuild archive "${COMMON[@]}" -scheme "$SCHEME" -destination "$DEST" -archivePath "$ARCHIVE" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
  # The Mac group needs a team, which an unsigned build has not.
  if [[ $PLATFORM == ios ]]; then python3 scripts/check_widgets.py "$(archived_app)"; fi
  echo "built $SCHEME $VERSION ($BUILD) $CONFIG unsigned; nothing kept (no Apple secrets)"
fi
