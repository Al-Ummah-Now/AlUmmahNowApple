#!/usr/bin/env bash
# App Store screenshots from the UI tests (UITests/*/StoreScreenshots.swift), on fixture data only:
#   scripts/screenshots.sh [all|viewer-ios|viewer-tv|viewer-mac|studio-ios|studio-mac|studio-widgets-ios|studio-widgets-mac|admin-ipad|admin-iphone|admin-mac] [out-dir]
# `make screenshots` runs all of them; Actions → "Store screenshots" runs them on CI and keeps them as an artifact.
#
# Output, in fastlane `deliver`'s layout (it picks the device from the image size):
#   <out>/<app>/<en-US|ar-SA>/<device>-<NN>-<screen>-<theme>.png
# Sizes: iPhone 6.9" 1320×2868 (iPhone 17 Pro Max), iPad 13" 2064×2752 (iPad Pro 13-inch (M5)),
# Apple TV 3840×2160 or 1920×1080, Mac 2880×1800 (the window, scaled and centred on the theme's page colour).
# studio-widgets-* are review pictures of Studio's widgets (WidgetFrames, WidgetScreenshots), not store frames and not in
# `all`: <out>/<app>/<folder>/<name>.png. admin-* are the same for the Admin app: its pages (AdminScreenshots) and its
# widgets (AdminWidgetFrames).
# Phones and the Admin app get dark and light; the other devices dark (AUN_SCREENSHOT_THEMES overrides).
set -euo pipefail
cd "$(dirname "$0")/.."

WHAT="${1:-all}"
OUT="${2:-build/screenshots}"
IOS_OS="${AUN_IOS_SIM_OS:-27.0}"
source scripts/simulator-runtime.sh
DERIVED="${AUN_DERIVED_DATA:-build/DerivedData}"
RESULTS="build/screenshot-results"
COMMON=(-workspace AlUmmahNow.xcworkspace -derivedDataPath "$DERIVED" -configuration Debug
        -skipPackagePluginValidation -skipMacroValidation
        # Store frames show the app's real name: no " QA" suffix in the status bar, Dock or window title.
        AUN_DISPLAY_SUFFIX=)
IPHONE="iPhone 17 Pro Max"
IPAD="iPad Pro 13-inch (M5)"
AUN_SCREENSHOT_LANGUAGES="${AUN_SCREENSHOT_LANGUAGES:-en,ar}"
mkdir -p "$OUT" "$RESULTS"

# The simulator's UDID for a device name on a runtime version, created when the runner has none.
simulator() { # name platform version
  python3 - "$1" "$2" "$3" <<'PY'
import json, subprocess, sys
name, platform, version = sys.argv[1:]
runtimes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j", "runtimes"]))["runtimes"]
version_suffix = version.replace(".", "-")
generic = f"com.apple.CoreSimulator.SimRuntime.{platform}-{version_suffix}"
runtime = next((r for r in runtimes if r["identifier"] == generic and r.get("isAvailable", True)), None)
if runtime is None:
    sys.exit(f"no {platform} {version} runtime")
devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j", "devices", "available"]))["devices"]
for d in devices.get(runtime["identifier"], []):
    if d["name"] == name:
        print(d["udid"]); sys.exit(0)
types = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j", "devicetypes"]))["devicetypes"]
kind = next((t["identifier"] for t in types if t["name"] == name), None)
if kind is None:
    sys.exit(f"no device type {name}")
print(subprocess.check_output(["xcrun", "simctl", "create", name, kind, runtime["identifier"]], text=True).strip())
PY
}

source scripts/review-display.sh
trap stop_virtual_display EXIT

# Override battery and signal and set the clock to 9:41 in both locales. In Arabic simctl rejected both «٩:٤١» and an
# ISO time with an offset (POSIX error 22), so Arabic tries an ISO time in UTC (the runner's zone), then the English
# forms, logs the one taken and, if none is, keeps the live clock rather than losing the frames. Changing the host
# clock instead disrupts XCTest timeouts.
status_bar_overrides() { # udid lang
  local rest=(--dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4
              --batteryState charged --batteryLevel 100)
  local times=("9:41")
  [[ "$2" == ar ]] && times=("$(date -u +%Y-%m-%d)T09:41:00Z" "09:41" "9:41")
  xcrun simctl status_bar "$1" clear || return 1
  local time
  for time in "${times[@]}"; do
    if xcrun simctl status_bar "$1" override --time "$time" "${rest[@]}" 2>/dev/null; then
      echo "status bar $2: time $time"
      return 0
    fi
    echo "status bar $2: simctl rejected time $time"
  done
  xcrun simctl status_bar "$1" override "${rest[@]}"
}

# Why a widget stayed blank: what its extension and the system's widget service said, and the extension's crash reports.
widget_logs() { # udid folder
  mkdir -p "$2"
  xcrun simctl spawn "$1" log show --last 15m --info --debug --style compact --predicate \
    'process == "StudioWidgets" OR (process == "chronod" AND eventMessage CONTAINS[c] "studio") OR eventMessage CONTAINS "StudioWidgets"' \
    2>&1 | tail -n 20000 > "$2/widgets.log" || true
  find "$HOME/Library/Logs/DiagnosticReports" -name "StudioWidgets*" -exec cp {} "$2/" \; 2>/dev/null || true
}

# Runs one target's StoreScreenshots test and files its attachments as <app>/<locale>/<device>-….png.
filing_failed=0
shoot() { # app scheme destination device themes [udid]
  local app="$1" scheme="$2" destination="$3" device="$4" themes="$5" udid="${6:-}"
  local signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
  # Signed for this machine, as Xcode does: the system hands a widget its settings (App Intents) only when the extension's
  # signature names its bundle ID.
  if [[ "$destination" == "platform=macOS" || "$app" == studio-widgets-ios ]]; then
    signing=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=)
  fi
  local test_command=(test-without-building "${COMMON[@]}" -scheme "$scheme" "${signing[@]}")
  if [[ -n "${AUN_TEST_XCTESTRUN:-}" ]]; then
    [[ -f "$AUN_TEST_XCTESTRUN" ]] || return 1
    test_command=(test-without-building -xctestrun "$AUN_TEST_XCTESTRUN" -parallel-testing-enabled NO
                  -test-timeouts-enabled YES -maximum-test-execution-time-allowance 1500
                  -retry-tests-on-failure -test-iterations 2 -test-repetition-relaunch-enabled YES)
  else
    if [[ -n "$udid" ]]; then
      xcrun simctl shutdown all 2>/dev/null || true
      xcrun simctl boot "$udid" 2>/dev/null || true
    fi
    xcodebuild build-for-testing "${COMMON[@]}" -scheme "$scheme" -destination "$destination" "${signing[@]}"
  fi
  # A simulator that is slow to close the app ends one of the Admin app's parts early: only that part runs again.
  if [[ "$app" == admin-* ]]; then
    test_command+=(-retry-tests-on-failure -test-iterations 2 -test-repetition-relaunch-enabled YES)
  fi
  # One pass per language. On a simulator the system itself switches language (and Eastern Arabic digits), so its own
  # chrome matches the app: the status bar's app name comes from the app's InfoPlist.strings and the clock uses Arabic digits.
  local only=("-only-testing:${scheme}UITests/StoreScreenshots${AUN_SCREENSHOT_TEST:-}")
  if [[ "$app" == studio-widgets-* ]]; then
    only=("-only-testing:${scheme}UITests/WidgetScreenshots${AUN_SCREENSHOT_TEST:-}")
    [[ -n "${AUN_SCREENSHOT_TEST:-}" ]] || only+=(-only-testing:AUNStudioWidgetsTests/WidgetFrames)
  elif [[ "$app" == admin-* ]]; then
    only=("-only-testing:${scheme}UITests/AdminScreenshots${AUN_SCREENSHOT_TEST:-}")
    # The widgets are drawn without a device's screen, so once is enough.
    [[ -n "${AUN_SCREENSHOT_TEST:-}" || "$device" == ipad ]] || only+=(-only-testing:AUNAdminWidgetsTests/AdminWidgetFrames)
  fi
  local lang
  for lang in ${AUN_SCREENSHOT_LANGUAGES//,/ }; do
    local bundle="$RESULTS/$app-$device-$lang.xcresult"
    rm -rf "$bundle" "${bundle%.xcresult}-first-attempt.xcresult" "$RESULTS/$app-$device-$lang"
    if [[ -n "$udid" ]]; then
      local prefs="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/Library/Preferences/.GlobalPreferences.plist"
      local locale="en_US"
      [[ "$lang" == ar ]] && locale="ar_SA@calendar=gregorian;numbers=arab"
      xcrun simctl shutdown "$udid" 2>/dev/null || true
      # Widgets stay on the Home Screen with the settings and words of the language they were placed in, so each language
      # starts on an empty one. Only on CI: a person's own simulator keeps what is on it.
      if [[ "$app" == studio-widgets-ios && -n "${CI:-}" ]]; then xcrun simctl erase "$udid"; fi
      # plutil edits the file in place (as fastlane snapshot does); `defaults write` on a path goes through cfprefsd's
      # cache and the booted simulator never saw it. The log line proves which language the pass runs in.
      [[ -f "$prefs" ]] || { mkdir -p "$(dirname "$prefs")"; plutil -create xml1 "$prefs"; }
      plutil -replace AppleLanguages -json "[\"$lang\"]" "$prefs"
      plutil -replace AppleLocale -string "$locale" "$prefs"
      echo "simulator $udid: $(plutil -extract AppleLanguages json -o - "$prefs") $(plutil -extract AppleLocale raw -o - "$prefs")"
      # iPad apps full screen: with windowed multitasking (Stage Manager style windows) on, every iPad frame showed the
      # window's resize corner. SpringBoard reads these when it starts, so they are written before the boot.
      if [[ "$device" == ipad ]]; then
        local board="${prefs%/*}/com.apple.springboard.plist"
        [[ -f "$board" ]] || plutil -create xml1 "$board"
        plutil -replace SBChamoisWindowingEnabled -bool NO "$board"
        plutil -replace SBMedusaMultitaskingEnabled -bool NO "$board"
        echo "simulator $udid: windowing $(plutil -extract SBChamoisWindowingEnabled raw -o - "$board")"
      fi
      # Boot, wait and set the status bar as one step with one retry: on the shared runner a boot sometimes dies
      # mid-way, and the status bar call then fails on a shut-down simulator (SimError 405).
      local booted=0 try
      for try in 1 2; do
        xcrun simctl boot "$udid" 2>/dev/null || true
        if xcrun simctl bootstatus "$udid" -b >/dev/null && xcrun simctl list devices booted | grep -q "$udid" \
          && { [[ "$device" == tv ]] || status_bar_overrides "$udid" "$lang"; }; then
          booted=1
          break
        fi
        echo "simulator $udid did not come up for $lang (try $try)"
        xcrun simctl shutdown "$udid" 2>/dev/null || true
      done
      ((booted)) || { echo "simulator $udid failed to boot twice" >&2; return 1; }
    fi
    # Keep screenshots and XCTest results, but skip verbose diagnostics, which can stall after the tests.
    # One retry: the shared runner sometimes loses the test runner while it bootstraps, or an app won't terminate.
    local attempt
    for attempt in 1 2; do
      rm -rf "$bundle"
      if TEST_RUNNER_AUN_SCREENSHOTS=1 TEST_RUNNER_AUN_REVIEW_SHOTS="${AUN_REVIEW_SHOTS:-0}" \
        TEST_RUNNER_AUN_SCREENSHOT_THEMES="${AUN_SCREENSHOT_THEMES:-$themes}" \
        TEST_RUNNER_AUN_SCREENSHOT_LANGUAGES="$lang" \
        xcodebuild "${test_command[@]}" -destination "$destination" \
        -collect-test-diagnostics never "${only[@]}" \
        -resultBundlePath "$bundle"; then
        break
      fi
      [[ "$app" == studio-widgets-ios ]] && widget_logs "$udid" "$OUT/$app/logs-$lang-$attempt"
      ((attempt == 2)) && return 1
      echo "screenshot pass $app $device $lang failed, retrying once"
      if [[ "$device" == iphone || "$device" == ipad ]]; then
        # A failed app termination can leave SpringBoard unable to launch the app again.
        if [[ -d "$bundle" ]]; then mv "$bundle" "${bundle%.xcresult}-first-attempt.xcresult"; fi
        xcrun simctl shutdown "$udid" 2>/dev/null || true
        xcrun simctl bootstatus "$udid" -b
        status_bar_overrides "$udid" "$lang"
      fi
    done
    xcrun xcresulttool export attachments --path "$bundle" --output-path "$RESULTS/$app-$device-$lang" >/dev/null
    if [[ "$app" == studio-widgets-* || "$app" == admin-* ]]; then
      python3 scripts/file-widget-frames.py "$RESULTS/$app-$device-$lang" "$OUT/$app"
      continue
    fi
    # A frame with text cut by its edge fails the run at the end, once every pass has filed its frames.
    python3 scripts/file-screenshots.py "$RESULTS/$app-$device-$lang" "$OUT/$app" "$device" || filing_failed=1
  done
  if [[ -n "$udid" ]]; then xcrun simctl shutdown "$udid" 2>/dev/null || true; fi
}

viewer_ios() {
  local device="${AUN_IOS_CAPTURE_DEVICE:-all}" udid
  case "$device" in
    all|ipad|iphone) ;;
    *) echo "Unknown iOS capture device: $device" >&2; return 2 ;;
  esac
  dyld_cache iOS "$IOS_OS"
  # On a single runner, capture iPad first to avoid restarting it after the iPhone pass (#75).
  if [[ "$device" != iphone ]]; then
    udid=$(simulator "$IPAD" iOS "$IOS_OS")
    shoot viewer-ios ViewerIOS "platform=iOS Simulator,id=$udid" ipad dark "$udid"
  fi
  if [[ "$device" != ipad ]]; then
    udid=$(simulator "$IPHONE" iOS "$IOS_OS")
    shoot viewer-ios ViewerIOS "platform=iOS Simulator,id=$udid" iphone "dark,light" "$udid"
  fi
}
viewer_tv() {
  resolve_tv
  dyld_cache tvOS "$tv_version"
  local udid="$tv_udid"
  shoot viewer-tv ViewerTV "platform=tvOS Simulator,id=$udid" tv dark "$udid"
}
viewer_mac() {
  hidpi_display
  shoot viewer-mac ViewerMac "platform=macOS" mac dark
}
studio_ios() {
  dyld_cache iOS "$IOS_OS"
  # iPad first: after the iPhone pass, GitHub's runner cancelled the job while the iPad simulator ran (#75).
  shoot studio-ios StudioIOS "platform=iOS Simulator,id=$(simulator "$IPAD" iOS "$IOS_OS")" ipad dark \
    "$(simulator "$IPAD" iOS "$IOS_OS")"
  shoot studio-ios StudioIOS "platform=iOS Simulator,id=$(simulator "$IPHONE" iOS "$IOS_OS")" iphone "dark,light" \
    "$(simulator "$IPHONE" iOS "$IOS_OS")"
}
studio_mac() {
  hidpi_display
  shoot studio-mac StudioMac "platform=macOS" mac dark
}
studio_widgets_ios() {
  dyld_cache iOS "$IOS_OS"
  local udid
  udid=$(simulator "$IPHONE" iOS "$IOS_OS")
  shoot studio-widgets-ios StudioIOS "platform=iOS Simulator,id=$udid" iphone "dark,light" "$udid"
}
studio_widgets_mac() {
  hidpi_display
  shoot studio-widgets-mac StudioMac "platform=macOS" mac "dark,light"
}
# Each device on its own: every page is an app launch, and both together outgrow a CI step.
admin_ipad() {
  dyld_cache iOS "$IOS_OS"
  local udid
  udid=$(simulator "$IPAD" iOS "$IOS_OS")
  shoot admin-ipad AdminIOS "platform=iOS Simulator,id=$udid" ipad dark,light "$udid"
}
admin_iphone() {
  dyld_cache iOS "$IOS_OS"
  local udid
  udid=$(simulator "$IPHONE" iOS "$IOS_OS")
  shoot admin-iphone AdminIOS "platform=iOS Simulator,id=$udid" iphone dark,light "$udid"
}
admin_mac() {
  hidpi_display
  shoot admin-mac AdminMac "platform=macOS" mac dark,light
}

case "$WHAT" in
  all) viewer_ios; viewer_tv; viewer_mac; studio_ios; studio_mac ;;
  viewer-ios) viewer_ios ;;
  viewer-tv) viewer_tv ;;
  viewer-mac) viewer_mac ;;
  studio-ios) studio_ios ;;
  studio-mac) studio_mac ;;
  studio-widgets-ios) studio_widgets_ios ;;
  studio-widgets-mac) studio_widgets_mac ;;
  admin-ipad) admin_ipad ;;
  admin-iphone) admin_iphone ;;
  admin-mac) admin_mac ;;
  *) echo "usage: $0 [all|viewer-ios|viewer-tv|viewer-mac|studio-ios|studio-mac|studio-widgets-ios|studio-widgets-mac|admin-ipad|admin-iphone|admin-mac] [out-dir]" >&2; exit 2 ;;
esac
find "$OUT" -name "*.png" | sort
((filing_failed == 0)) || { echo "::error::some frames failed filing (see the errors above)" >&2; exit 1; }
