#!/usr/bin/env bash
# Release builds, run only by .github/workflows/release.yml: scripts/release.sh <scheme> <config> <out-dir>
#   <scheme>  StudioMac | StudioIOS | ViewerIOS | ViewerTV | ViewerMac
#   <config>  Release (production) or QA
# Version and build number come from AUN_VERSION / AUN_BUILD_NUMBER (scripts/release-version.sh, from the tag).
#
# Without signing secrets it builds unsigned artifacts, so the pipeline is proven before the owner's Apple
# credentials exist, and says which secret is missing. With them:
#   StudioIOS, ViewerIOS  App Store Connect upload (TestFlight, iPhone + iPad)
#   ViewerTV              App Store Connect upload (TestFlight, Apple TV)
#   ViewerMac, StudioMac  App Store Connect upload (TestFlight for Mac, Mac App Store build)
# Signing uses an App Store Connect API key (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8) for team APPLE_TEAM_ID. Nothing is
# signed for development: every app is archived unsigned, ad hoc signed with its own entitlements
# (scripts/adhoc_sign_archive.py), and only the export signs it, with the cloud-managed Apple Distribution certificate
# (App Store). Archiving with automatic signing made a new "Apple Development: Created via API" certificate on every fresh runner until the team hit its limit (v0.1.10, 2026-12-18); each build now fails if
# the team's development certificate count grew. Nothing secret is written to the repo; the key file lives in
# $RUNNER_TEMP and is deleted at exit.
#
# AUN_STUDIO_WIDGETS=off (repository variable STUDIO_WIDGETS) leaves Studio's widgets out.
#
# AUN_SIGNED_DRY_RUN=1 (workflow_dispatch input signed_dry_run) signs and exports exactly as a release does but never
# uploads or keeps the signed files: it checks the export kept every entitlement and used a distribution
# certificate.
set -euo pipefail
cd "$(dirname "$0")/.."

SCHEME="${1:?StudioMac|StudioIOS|ViewerIOS|ViewerTV|ViewerMac}"
CONFIG="${2:?Release|QA}"
OUT="${3:?out dir}"
case "$CONFIG" in Release | QA) ;; *) echo "config must be Release or QA" >&2; exit 2 ;; esac
BRAND="${AUN_BRAND:-default}"  # the brand scripts/generate.sh made the project for
eval "$(python3 scripts/brands.py shell "$BRAND")"
case "$SCHEME" in
  StudioMac) KIND=store-mac; DEST="generic/platform=macOS"; FILE="${BRAND_TOKEN}Studio"; TITLE="$BRAND_NAME Studio"; OS=macOS ;;
  StudioIOS) KIND=store; DEST="generic/platform=iOS"; FILE="${BRAND_TOKEN}Studio"; TITLE="$BRAND_NAME Studio"; OS=iOS ;;
  ViewerIOS) KIND=store; DEST="generic/platform=iOS"; FILE="$BRAND_TOKEN"; TITLE="$BRAND_NAME"; OS=iOS ;;
  ViewerTV) KIND=store; DEST="generic/platform=tvOS"; FILE="$BRAND_TOKEN"; TITLE="$BRAND_NAME"; OS=tvOS ;;
  ViewerMac) KIND=store-mac; DEST="generic/platform=macOS"; FILE="$BRAND_TOKEN"; TITLE="$BRAND_NAME"; OS=macOS ;;
  *) echo "usage: $0 StudioMac|StudioIOS|ViewerIOS|ViewerTV|ViewerMac Release|QA <out-dir>" >&2; exit 2 ;;
esac
mkdir -p "$OUT"
DERIVED="${AUN_DERIVED_DATA:-build/DerivedData}"
WORK="${RUNNER_TEMP:-$(mktemp -d)}/aun-release-$SCHEME-$CONFIG"
rm -rf "$WORK" && mkdir -p "$WORK"
cleanup() {
  rm -f "$WORK/AuthKey.p8"
}
trap cleanup EXIT

SIGNED=0
DRY_RUN="${AUN_SIGNED_DRY_RUN:-0}"
AUTH=()
MISSING=()
for name in APPLE_TEAM_ID ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8; do
  [[ -n "${!name:-}" ]] || MISSING+=("$name")
done
if ((${#MISSING[@]} == 0)); then
  SIGNED=1
  printf '%s' "$ASC_KEY_P8" > "$WORK/AuthKey.p8"
  AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$WORK/AuthKey.p8"
        -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  DEV_CERTS_BEFORE=$(python3 scripts/asc_app_records.py --dev-certificates)
else
  echo "::notice title=$SCHEME $CONFIG unsigned::Missing secret(s): ${MISSING[*]}. Built unsigned, nothing uploaded (docs/RELEASING.md)."
fi

VERSION="${AUN_VERSION:-0.1.0}"
BUILD="${AUN_BUILD_NUMBER:-1}"
COMMON=(-workspace AlUmmahNow.xcworkspace -derivedDataPath "$DERIVED" -configuration "$CONFIG"
        -skipPackagePluginValidation -skipMacroValidation
        MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD")
SUFFIX=$([[ "$CONFIG" == QA ]] && echo "-qa" || echo "")
PRETTY_SUFFIX=$([[ "$CONFIG" == QA ]] && echo " QA" || echo "")
ARCHIVE="$WORK/$SCHEME.xcarchive"
# Ad hoc signing has no provisioning profile, so it cannot carry universal links (restricted
# entitlements kill the app at launch); those builds use the Debug entitlements (sandbox only).
# (Only the Mac app targets read AUN_ENTITLEMENTS_VARIANT, so the package targets are untouched.)
PLAIN_ENTITLEMENTS="AUN_ENTITLEMENTS_VARIANT=.debug"

export_options() { # method destination
  cat > "$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>$1</string>
  <key>destination</key><string>$2</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>${APPLE_TEAM_ID:-}</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
}

# Archives with no signing identity at all (so Xcode never asks for a development certificate or profile), then ad hoc
# signs the bundles with their entitlements so the export keeps them.
archive_for_distribution() {
  local args=("${COMMON[@]}" -scheme "$SCHEME" -destination "$DEST" DEVELOPMENT_TEAM="$APPLE_TEAM_ID")
  xcodebuild archive "${args[@]}" -archivePath "$ARCHIVE" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
  python3 scripts/adhoc_sign_archive.py "$ARCHIVE" "${args[@]}"
  # Before anything is exported or uploaded: the App Clip is inside, with the app's version, and tied to the app.
  if [[ "$SCHEME" == ViewerIOS ]]; then python3 scripts/check_app_clip.py --signed "$(archived_app)"; fi
}

# Signs with distribution signing only (ExportOptions.plist from export_options); a dry run keeps the result in
# $WORK/export and checks it, a release uploads it.
export_archive() {
  xcodebuild -exportArchive "${AUTH[@]}" -archivePath "$ARCHIVE" -exportPath "$WORK/export" \
    -exportOptionsPlist "$WORK/ExportOptions.plist"
}

# Dry run: the exported app kept the archive's entitlements and is distribution signed.
check_export() {
  local app pkg
  rm -rf "$WORK/exported"
  app=$(find "$WORK/export" -maxdepth 1 -name "*.app" | head -1)
  if [[ -z "$app" ]] && pkg=$(find "$WORK/export" -maxdepth 1 -name "*.ipa" | head -1) && [[ -n "$pkg" ]]; then
    ditto -x -k "$pkg" "$WORK/exported" && app=$(find "$WORK/exported/Payload" -maxdepth 1 -name "*.app" | head -1)
  elif [[ -z "$app" ]] && pkg=$(find "$WORK/export" -maxdepth 1 -name "*.pkg" | head -1) && [[ -n "$pkg" ]]; then
    pkgutil --expand-full "$pkg" "$WORK/exported" && app=$(find "$WORK/exported" -name "*.app" -maxdepth 4 | head -1)
  fi
  [[ -n "$app" ]] || { echo "::error::$SCHEME $CONFIG: no app in the export ($(ls "$WORK/export"))"; exit 1; }
  # `|| return`: settle_widgets asks in an `if`, where a failing line alone does not end the function.
  python3 scripts/adhoc_sign_archive.py --check "$ARCHIVE" "$app" || return 1
  if [[ "$SCHEME" == ViewerIOS ]]; then python3 scripts/check_app_clip.py --exported "$app" || return 1; fi
  if [[ $WIDGETS == 1 ]]; then python3 scripts/check_studio_widgets.py --signed "$app" || return 1; fi
}

# Studio's widgets are an extension with its own app ID and an App Group, which on iPhone has to exist on Apple's
# developer site (docs/RELEASING.md, "Studio's widgets"). So Studio is first signed with them and nothing uploaded; when
# Apple refuses, or the repository variable STUDIO_WIDGETS is "off", Studio ships without its widgets and the run says so.
# Studio then has no widgets page either. An extension that was built wrong still fails the run: that is our own fault.
WIDGETS=0
settle_widgets() {
  local app reason
  app=$(archived_app)
  python3 scripts/check_studio_widgets.py --signed "$app"
  if [[ "${AUN_STUDIO_WIDGETS:-}" == off ]]; then
    reason="the repository variable STUDIO_WIDGETS is off"
  else
    export_options app-store-connect export
    WIDGETS=1
    # A subshell: check_export leaves the script when it finds nothing.
    if export_archive && (check_export); then
      rm -rf "$WORK/export" "$WORK/exported"
      return 0
    fi
    WIDGETS=0
    reason="Apple did not sign the widget extension or its App Group (see the error above, and docs/RELEASING.md, Studio's widgets)"
  fi
  echo "::warning title=$SCHEME $CONFIG ships without widgets::$reason"
  rm -rf "$WORK/export" "$WORK/exported"
  python3 scripts/check_studio_widgets.py --remove "$app"
  python3 scripts/adhoc_sign_archive.py --without-app-groups "$ARCHIVE" "${COMMON[@]}" -scheme "$SCHEME" \
    -destination "$DEST" DEVELOPMENT_TEAM="$APPLE_TEAM_ID"
  python3 scripts/check_studio_widgets.py --absent "$app"
}

# A release build must not have made a development certificate (the count is read before and after).
check_dev_certificates() {
  [[ $SIGNED == 1 ]] || return 0
  local after
  after=$(python3 scripts/asc_app_records.py --dev-certificates)
  if [[ -n "$DEV_CERTS_BEFORE" && -n "$after" ]] && ((after > DEV_CERTS_BEFORE)); then
    echo "::error title=$SCHEME $CONFIG made a development certificate::The team had $DEV_CERTS_BEFORE development certificate(s) before this build and $after after. Release builds must sign for distribution only (scripts/release.sh)."
    exit 1
  fi
  echo "development certificates: ${DEV_CERTS_BEFORE:-?} before, ${after:-?} after"
}

# The .app inside an archive.
archived_app() { echo "$ARCHIVE/Products/Applications/$(ls "$ARCHIVE/Products/Applications" | head -1)"; }
# Its Info.plist (macOS apps keep it under Contents/).
app_plist() {
  local app
  app=$(archived_app)
  if [[ -f "$app/Contents/Info.plist" ]]; then echo "$app/Contents/Info.plist"; else echo "$app/Info.plist"; fi
}

# A Mac app as a .zip, under the app's display name.
package_mac() { # app name-without-extension
  mkdir -p "$WORK/pkg"
  local pretty="$WORK/pkg/$TITLE$PRETTY_SUFFIX.app"
  ditto "$1" "$pretty"
  ditto -c -k --keepParent "$pretty" "$OUT/$2.zip"
}

if [[ $SIGNED == 1 ]]; then
  # No development signing (it needs a development certificate, and for tvOS a registered Apple TV): the export
  # does all the signing with App Store distribution signing.
  archive_for_distribution
  if [[ "$SCHEME" == Studio* ]]; then settle_widgets; fi
  # Without an App Store Connect app record the upload fails with "Error Downloading App Information"; name the
  # record to create instead (scripts/asc_app_records.py, read-only). Each app is its own job, so the others go on.
  BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$(app_plist)")
  if [[ $DRY_RUN == 1 ]]; then
    python3 scripts/asc_app_records.py --require "$BUNDLE_ID" || echo "::notice::Dry run: exporting without uploading anyway."
    export_options app-store-connect export
    export_archive
    check_export
    echo "$SCHEME $CONFIG: signed dry run passed; nothing uploaded or kept" | tee "$OUT/$SCHEME$SUFFIX-dry-run.txt"
  else
    python3 scripts/asc_app_records.py --require "$BUNDLE_ID" || exit 1
    # Uploads to App Store Connect; the build appears in TestFlight after processing. Never submitted for review.
    export_options app-store-connect upload
    export_archive
    echo "uploaded $SCHEME $VERSION ($BUILD) $CONFIG to App Store Connect" > "$OUT/$SCHEME$SUFFIX-upload.txt"
  fi
  check_dev_certificates
elif [[ $KIND == store-mac ]]; then
  # Ad hoc, so the Mac app can be opened from the artifact (right-click Open the first time).
  xcodebuild archive "${COMMON[@]}" -scheme "$SCHEME" -destination "$DEST" -archivePath "$ARCHIVE" \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= "$PLAIN_ENTITLEMENTS"
  package_mac "$(archived_app)" "$FILE$SUFFIX-$VERSION-macOS-unsigned"
else
  # Proves the device build; an unsigned archive cannot be installed or uploaded.
  xcodebuild archive "${COMMON[@]}" -scheme "$SCHEME" -destination "$DEST" \
    -archivePath "$ARCHIVE" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
  if [[ "$SCHEME" == ViewerIOS ]]; then python3 scripts/check_app_clip.py "$(archived_app)"; fi
  if [[ "$SCHEME" == StudioIOS ]]; then python3 scripts/check_studio_widgets.py "$(archived_app)"; fi
  ditto -c -k --keepParent "$ARCHIVE" "$OUT/$FILE$SUFFIX-$VERSION-$OS-unsigned.xcarchive.zip"
fi
# The archive must be the brand this release is for, whatever brand the project was last generated for.
PLIST=$(app_plist)
APP_BRAND=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["id"])' \
  "$(find "$(archived_app)" -name Brand.json -not -path "*/PlugIns/*" -not -path "*/AppClips/*" | head -1)")
if [[ "$APP_BRAND" != "$BRAND" ]]; then
  echo "::error::$SCHEME archived as brand '$APP_BRAND', expected '$BRAND' (scripts/generate.sh)"
  exit 1
fi
# The archive must carry the version and build number from the tag.
GOT_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")
GOT_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")
if [[ "$GOT_VERSION" != "$VERSION" || "$GOT_BUILD" != "$BUILD" ]]; then
  echo "::error::$SCHEME archived as $GOT_VERSION ($GOT_BUILD), expected $VERSION ($BUILD)"
  exit 1
fi
echo "$SCHEME $CONFIG: version $GOT_VERSION, build $GOT_BUILD"
ls -la "$OUT"
