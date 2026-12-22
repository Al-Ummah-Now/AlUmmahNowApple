#!/usr/bin/env bash
# Release builds, run only by .github/workflows/release.yml: scripts/release.sh <scheme> <config> <out-dir>
#   <scheme>  StudioMac | StudioIOS | ViewerIOS | ViewerTV | ViewerMac
#   <config>  Release (production) or QA
# Version and build number come from AUN_VERSION / AUN_BUILD_NUMBER (scripts/release-version.sh, from the tag).
#
# Without signing secrets it builds unsigned artifacts, so the pipeline is proven before the owner's Apple
# credentials exist, and says which secret is missing. With them:
#   StudioMac             Developer ID signed, notarized and stapled .zip and .dmg (attached to the GitHub release)
#   StudioIOS, ViewerIOS  App Store Connect upload (TestFlight, iPhone + iPad)
#   ViewerTV              App Store Connect upload (TestFlight, Apple TV)
#   ViewerMac             App Store Connect upload (TestFlight for Mac, Mac App Store build)
# Signing uses an App Store Connect API key (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8) for team APPLE_TEAM_ID. Nothing is
# signed for development: every app is archived unsigned, ad hoc signed with its own entitlements
# (scripts/adhoc_sign_archive.py), and only the export signs it, with the cloud-managed Apple Distribution certificate
# (App Store) or the exported Developer ID Application certificate (DEVELOPER_ID_P12 base64, DEVELOPER_ID_P12_PASSWORD,
# Studio for Mac) in a throwaway keychain. Archiving with automatic signing made a new "Apple Development: Created via
# API" certificate on every fresh runner until the team hit its limit (v0.1.10, 2026-12-18); each build now fails if
# the team's development certificate count grew. Nothing secret is written to the repo; the key file lives in
# $RUNNER_TEMP and is deleted at exit.
#
# AUN_SIGNED_DRY_RUN=1 (workflow_dispatch input signed_dry_run) signs and exports exactly as a release does but never
# uploads, notarizes or keeps the signed files: it checks the export kept every entitlement and used a distribution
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
  StudioMac) KIND=developer-id; DEST="generic/platform=macOS"; FILE="${BRAND_TOKEN}Studio"; TITLE="$BRAND_NAME Studio" ;;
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
  rm -f "$WORK/AuthKey.p8" "$WORK/developer-id.p12"
  [[ -f "$WORK/release.keychain-db" ]] && security delete-keychain "$WORK/release.keychain-db" || true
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
# Ad hoc and certificate-only signing have no provisioning profile, so they cannot carry universal links (restricted
# entitlements kill the app at launch); those builds use the Debug entitlements (sandbox only).
# (Only the Mac app targets read AUN_ENTITLEMENTS_VARIANT, so the package targets are untouched.)
PLAIN_ENTITLEMENTS="AUN_ENTITLEMENTS_VARIANT=.debug"

export_options() { # method destination [signing certificate]
  local certificate=""
  [[ -n "${3:-}" ]] && certificate="<key>signingCertificate</key><string>$3</string>"
  cat > "$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>$1</string>
  <key>destination</key><string>$2</string>
  <key>signingStyle</key><string>automatic</string>
  $certificate
  <key>teamID</key><string>${APPLE_TEAM_ID:-}</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
}

# Archives with no signing identity at all (so Xcode never asks for a development certificate or profile), then ad hoc
# signs the bundles with their entitlements so the export keeps them. Extra arguments are build settings.
archive_for_distribution() {
  local args=("${COMMON[@]}" -scheme "$SCHEME" -destination "$DEST" DEVELOPMENT_TEAM="$APPLE_TEAM_ID" "$@")
  xcodebuild archive "${args[@]}" -archivePath "$ARCHIVE" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
  python3 scripts/adhoc_sign_archive.py "$ARCHIVE" "${args[@]}"
  # Before anything is exported or uploaded: the App Clip is inside, with the app's version, and tied to the app.
  if [[ "$SCHEME" == ViewerIOS ]]; then python3 scripts/check_app_clip.py --signed "$(archived_app)"; fi
}

# Signs with distribution signing only (ExportOptions.plist from export_options); a dry run keeps the result in
# $WORK/export and checks it, a release uploads it or leaves it there for notarization.
export_archive() {
  xcodebuild -exportArchive "${AUTH[@]}" -archivePath "$ARCHIVE" -exportPath "$WORK/export" \
    -exportOptionsPlist "$WORK/ExportOptions.plist"
}

# Dry run: the exported app kept the archive's entitlements and is distribution signed.
check_export() {
  local app pkg
  app=$(find "$WORK/export" -maxdepth 1 -name "*.app" | head -1)
  if [[ -z "$app" ]] && pkg=$(find "$WORK/export" -maxdepth 1 -name "*.ipa" | head -1) && [[ -n "$pkg" ]]; then
    ditto -x -k "$pkg" "$WORK/exported" && app=$(find "$WORK/exported/Payload" -maxdepth 1 -name "*.app" | head -1)
  elif [[ -z "$app" ]] && pkg=$(find "$WORK/export" -maxdepth 1 -name "*.pkg" | head -1) && [[ -n "$pkg" ]]; then
    pkgutil --expand-full "$pkg" "$WORK/exported" && app=$(find "$WORK/exported" -name "*.app" -maxdepth 4 | head -1)
  fi
  [[ -n "$app" ]] || { echo "::error::$SCHEME $CONFIG: no app in the export ($(ls "$WORK/export"))"; exit 1; }
  python3 scripts/adhoc_sign_archive.py --check "$ARCHIVE" "$app"
  if [[ "$SCHEME" == ViewerIOS ]]; then python3 scripts/check_app_clip.py --exported "$app"; fi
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

# A Mac app as a .zip (and a .dmg for Studio), under the app's display name.
package_mac() { # app name-without-extension with-dmg
  mkdir -p "$WORK/pkg"
  local pretty="$WORK/pkg/$TITLE$PRETTY_SUFFIX.app"
  ditto "$1" "$pretty"
  ditto -c -k --keepParent "$pretty" "$OUT/$2.zip"
  if [[ "$3" == dmg ]]; then
    ln -s /Applications "$WORK/pkg/Applications"
    rm -rf "$DERIVED/Build"
    rm -f "$OUT/$2.dmg"
    # On macOS 26/27 runners, `hdiutil create -srcfolder` is deprecated and fails with ENOSPC when auto-sizing
    # the staging image; `diskutil image create from` builds the same compressed UDZO .dmg cleanly.
    if diskutil image create from --help >/dev/null 2>&1; then
      diskutil image create from --format UDZO --volumeName "$TITLE" "$WORK/pkg" "$OUT/$2.dmg" >/dev/null
    else
      hdiutil create -volname "$TITLE" -srcfolder "$WORK/pkg" -ov -format UDZO "$OUT/$2.dmg" >/dev/null
    fi
  fi
}

case "$KIND" in
  developer-id)
    NAME="$FILE$SUFFIX-$VERSION-macOS"
    if [[ $SIGNED == 1 ]]; then
      if [[ -z "${DEVELOPER_ID_P12:-}" ]]; then
        echo "::error title=$SCHEME $CONFIG not signed::An App Store Connect API key cannot use cloud-managed Developer ID certificates. Add the DEVELOPER_ID_P12 and DEVELOPER_ID_P12_PASSWORD secrets (docs/RELEASING.md, owner checklist step 2)."
        exit 1
      fi
      # A Developer ID Application certificate exported by the account holder, in a throwaway keychain. App Store
      # Connect API keys cannot use cloud-managed Developer ID certificates ("Cloud signing permission error"), so
      # this is how Studio for Mac gets signed on CI (docs/RELEASING.md).
      printf '%s' "$DEVELOPER_ID_P12" | base64 --decode > "$WORK/developer-id.p12"
      KEYCHAIN_PASSWORD=$(uuidgen)
      security create-keychain -p "$KEYCHAIN_PASSWORD" "$WORK/release.keychain-db"
      security set-keychain-settings -lut 3600 "$WORK/release.keychain-db"
      security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$WORK/release.keychain-db"
      security import "$WORK/developer-id.p12" -k "$WORK/release.keychain-db" -P "${DEVELOPER_ID_P12_PASSWORD:-}" \
        -T /usr/bin/codesign
      security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASSWORD" "$WORK/release.keychain-db" >/dev/null
      security list-keychains -d user -s "$WORK/release.keychain-db" $(security list-keychains -d user | tr -d '"')
      # The export signs with the keychain certificate above and makes a Developer ID provisioning profile through
      # the API key, which keeps universal links, passkeys and push.
      archive_for_distribution ENABLE_HARDENED_RUNTIME=YES
      export_options developer-id export "Developer ID Application"
      if export_archive; then
        APP=$(find "$WORK/export" -maxdepth 1 -name "*.app" | head -1)
      else
        # No Developer ID profile could be made: sign with the certificate alone. Without a profile the build has to
        # leave out the restricted entitlements (universal links, passkey domains, push); "Sign in another way" works.
        echo "::warning title=$SCHEME $CONFIG::No Developer ID provisioning profile; signed with the DEVELOPER_ID_P12 certificate only, without universal links, passkey domains or push."
        rm -rf "$ARCHIVE"
        xcodebuild archive "${COMMON[@]}" -scheme "$SCHEME" -destination "$DEST" \
          -archivePath "$ARCHIVE" DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Manual "$PLAIN_ENTITLEMENTS" \
          CODE_SIGN_IDENTITY="Developer ID Application" OTHER_CODE_SIGN_FLAGS="--timestamp" ENABLE_HARDENED_RUNTIME=YES
        APP=$(archived_app)
      fi
      codesign -dv "$APP" 2>&1 | grep -q "flags=.*runtime" || {
        echo "::error::$SCHEME $CONFIG: the signed app has no hardened runtime, so notarization would refuse it"; exit 1; }
    fi
    if [[ $SIGNED == 1 && $DRY_RUN == 1 ]]; then
      [[ "$APP" == "$WORK/export/"* ]] && check_export
      check_dev_certificates
      echo "$SCHEME $CONFIG: signed dry run passed; not notarized, nothing kept" | tee "$OUT/$SCHEME$SUFFIX-dry-run.txt"
    elif [[ $SIGNED == 1 ]]; then
      ditto -c -k --keepParent "$APP" "$WORK/notarize.zip"
      xcrun notarytool submit "$WORK/notarize.zip" --key "$WORK/AuthKey.p8" --key-id "$ASC_KEY_ID" \
        --issuer "$ASC_ISSUER_ID" --wait --timeout 30m
      xcrun stapler staple "$APP"
      spctl --assess --type execute --verbose=2 "$APP"
    else
      # Ad hoc: runs on the machine that builds it; other Macs need a right-click Open (Gatekeeper).
      xcodebuild archive "${COMMON[@]}" -scheme "$SCHEME" -destination "$DEST" \
        -archivePath "$ARCHIVE" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= "$PLAIN_ENTITLEMENTS"
      APP=$(archived_app)
      NAME="$NAME-unsigned"
    fi
    [[ $SIGNED == 1 && $DRY_RUN == 1 ]] || package_mac "$APP" "$NAME" dmg
    if [[ $SIGNED == 1 && $DRY_RUN != 1 ]]; then
      check_dev_certificates
      xcrun notarytool submit "$OUT/$NAME.dmg" --key "$WORK/AuthKey.p8" --key-id "$ASC_KEY_ID" \
        --issuer "$ASC_ISSUER_ID" --wait --timeout 30m
      xcrun stapler staple "$OUT/$NAME.dmg"
    fi
    ;;
  store | store-mac)
    if [[ $SIGNED == 1 ]]; then
      # No development signing (it needs a development certificate, and for tvOS a registered Apple TV): the export
      # does all the signing with App Store distribution signing.
      archive_for_distribution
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
      package_mac "$(archived_app)" "$FILE$SUFFIX-$VERSION-macOS-unsigned" no-dmg
    else
      # Proves the device build; an unsigned archive cannot be installed or uploaded.
      xcodebuild archive "${COMMON[@]}" -scheme "$SCHEME" -destination "$DEST" \
        -archivePath "$ARCHIVE" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
      if [[ "$SCHEME" == ViewerIOS ]]; then python3 scripts/check_app_clip.py "$(archived_app)"; fi
      ditto -c -k --keepParent "$ARCHIVE" "$OUT/$FILE$SUFFIX-$VERSION-$OS-unsigned.xcarchive.zip"
    fi
    ;;
esac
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
