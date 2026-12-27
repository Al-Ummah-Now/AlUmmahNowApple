# Signing and exporting an archive, for scripts/release.sh and scripts/admin-release.sh (sourced, not run). They set SCHEME,
# CONFIG, ARCHIVE, WORK, AUTH, APPLE_TEAM_ID and ARCHIVE_ARGS (what the archive was built with).

# ExportOptions.plist. EXPORT_EXTRA is one more key, if a script needs it.
export_options() { # method destination
  cat > "$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>$1</string>
  <key>destination</key><string>$2</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>${APPLE_TEAM_ID:-}</string>
  <key>manageAppVersionAndBuildNumber</key><false/>${EXPORT_EXTRA:-}
</dict></plist>
PLIST
}

# The .app inside an archive.
archived_app() { echo "$ARCHIVE/Products/Applications/$(ls "$ARCHIVE/Products/Applications" | head -1)"; }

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
  if [[ $WIDGETS == 1 ]]; then python3 scripts/check_widgets.py --signed "$app" || return 1; fi
}

# The widgets are an extension with its own app ID and an App Group, which on iPhone has to exist on Apple's developer site
# (docs/RELEASING.md, "Widgets"). So the app is first signed with them and nothing uploaded; when Apple refuses, the app ships
# without its widgets and the run says so. It then has no widgets page either. An extension that was built wrong still fails
# the run: that is our own fault. `settle_widgets <reason>` leaves them out without trying.
WIDGETS=0
settle_widgets() {
  local app reason="${1:-}"
  app=$(archived_app)
  python3 scripts/check_widgets.py --signed "$app"
  if [[ -z "$reason" ]]; then
    export_options app-store-connect export
    WIDGETS=1
    # A subshell: check_export leaves the script when it finds nothing.
    if export_archive && (check_export); then
      rm -rf "$WORK/export" "$WORK/exported"
      return 0
    fi
    WIDGETS=0
    reason="Apple did not sign the widget extension or its App Group (see the error above, and docs/RELEASING.md, Widgets)"
  fi
  echo "::warning title=$SCHEME $CONFIG ships without widgets::$reason"
  rm -rf "$WORK/export" "$WORK/exported"
  python3 scripts/check_widgets.py --remove "$app"
  python3 scripts/adhoc_sign_archive.py --without-app-groups "$ARCHIVE" "${ARCHIVE_ARGS[@]}"
  python3 scripts/check_widgets.py --absent "$app"
}

# The Mac viewer's Push Notifications have to be on for its app ID at Apple (docs/RELEASING.md, "Notifications on the Mac
# viewer"). So the app is first signed with them and nothing uploaded; when Apple refuses, or signs it without them, the
# app ships without notifications and the run says so. It then doesn't ask for permission either.
settle_push() {
  export_options app-store-connect export
  # A subshell: check_export leaves the script when it finds nothing.
  if export_archive && (check_export); then
    rm -rf "$WORK/export" "$WORK/exported"
    return 0
  fi
  echo "::warning title=$SCHEME $CONFIG ships without notifications::Apple did not sign the app with Push Notifications (see the error above, and docs/RELEASING.md, Notifications on the Mac viewer)"
  rm -rf "$WORK/export" "$WORK/exported"
  python3 scripts/adhoc_sign_archive.py --without-push "$ARCHIVE" "${ARCHIVE_ARGS[@]}"
}
