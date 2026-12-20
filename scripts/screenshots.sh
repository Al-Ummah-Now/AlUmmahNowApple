#!/usr/bin/env bash
# App Store screenshots from the UI tests (UITests/*/StoreScreenshots.swift), on fixture data only:
#   scripts/screenshots.sh [all|viewer-ios|viewer-tv|viewer-mac|studio-ios|studio-mac] [out-dir]
# `make screenshots` runs all of them; Actions → "Store screenshots" runs them on CI and keeps them as an artifact.
#
# Output, in fastlane `deliver`'s layout (it picks the device from the image size):
#   <out>/<app>/<en-US|ar-SA>/<device>-<NN>-<screen>-<theme>.png
# Sizes: iPhone 6.9" 1320×2868 (iPhone 17 Pro Max), iPad 13" 2064×2752 (iPad Pro 13-inch (M5)),
# Apple TV 3840×2160 or 1920×1080, Mac 2880×1800 (the window, scaled and centred on the theme's page colour).
# Phones get dark and light; the other devices dark (AUN_SCREENSHOT_THEMES overrides).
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

virtual_display_pid=""
stop_virtual_display() { [[ -z "$virtual_display_pid" ]] || kill "$virtual_display_pid" 2>/dev/null || true; }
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

# Runs one target's StoreScreenshots test and files its attachments as <app>/<locale>/<device>-….png.
filing_failed=0
shoot() { # app scheme destination device themes [udid]
  local app="$1" scheme="$2" destination="$3" device="$4" themes="$5" udid="${6:-}"
  local signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
  [[ "$destination" == "platform=macOS" ]] && signing=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=)
  local test_command=(test-without-building "${COMMON[@]}" -scheme "$scheme" "${signing[@]}")
  if [[ -n "${AUN_TEST_XCTESTRUN:-}" ]]; then
    [[ -f "$AUN_TEST_XCTESTRUN" ]] || return 1
    test_command=(test-without-building -xctestrun "$AUN_TEST_XCTESTRUN" -parallel-testing-enabled NO
                  -test-timeouts-enabled YES -maximum-test-execution-time-allowance 600
                  -retry-tests-on-failure -test-iterations 2 -test-repetition-relaunch-enabled YES)
  else
    if [[ -n "$udid" ]]; then
      xcrun simctl shutdown all 2>/dev/null || true
      xcrun simctl boot "$udid" 2>/dev/null || true
    fi
    xcodebuild build-for-testing "${COMMON[@]}" -scheme "$scheme" -destination "$destination" "${signing[@]}"
  fi
  # One pass per language. On a simulator the system itself switches language (and Eastern Arabic digits), so its own
  # chrome matches the app: the status bar's app name comes from the app's InfoPlist.strings and the clock uses Arabic digits.
  local lang
  for lang in ${AUN_SCREENSHOT_LANGUAGES//,/ }; do
    local bundle="$RESULTS/$app-$device-$lang.xcresult"
    rm -rf "$bundle" "${bundle%.xcresult}-first-attempt.xcresult" "$RESULTS/$app-$device-$lang"
    if [[ -n "$udid" ]]; then
      local prefs="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/Library/Preferences/.GlobalPreferences.plist"
      local locale="en_US"
      [[ "$lang" == ar ]] && locale="ar_SA@calendar=gregorian;numbers=arab"
      xcrun simctl shutdown "$udid" 2>/dev/null || true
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
        -collect-test-diagnostics never -only-testing:"${scheme}UITests/StoreScreenshots${AUN_SCREENSHOT_TEST:-}" \
        -resultBundlePath "$bundle"; then
        break
      fi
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
# Mac review frames at the window's native 2x. GitHub's hosted runner has one 1x display (1024x768, 1x modes up to
# 1920x1080, none HiDPI), so a HiDPI virtual display (scripts/virtual-display.m) becomes the main one and the windows
# open there. If the runner refuses it, the display goes to 1920x1080 so the window keeps its full 1100x680 pt size at
# 1x. Never fails the run; the frames are cropped to the window with no upscaling and no letterbox
# (scripts/file-screenshots.py).
hidpi_display() {
  [[ "${AUN_REVIEW_SHOTS:-0}" == 1 && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || return 0
  command -v displayplacer >/dev/null || brew install -q displayplacer >/dev/null 2>&1 || return 0
  local list phys vid="" big tool="build/virtual-display" ids="build/virtual-display.id"
  list=$(displayplacer list 2>&1 || true)
  printf '%s\n' "$list" | grep -E "Persistent screen id|Contextual screen id|Resolution:|Scaling" | head -12 || true
  phys=$(printf '%s\n' "$list" | awk '/Contextual screen id:/ {print $4; exit}' || true)
  mkdir -p build
  if clang -fobjc-arc -framework Foundation -framework CoreGraphics scripts/virtual-display.m -o "$tool" 2>&1; then
    "$tool" >"$ids" 2>&1 &
    virtual_display_pid=$!
    sleep 3
    vid=$(head -1 "$ids" | grep -E '^[0-9]+$' || true)
  fi
  # displayplacer needs a mode for every screen it is given: the physical one keeps its current mode, the virtual one
  # takes its 1440x1100 HiDPI mode (scaling:on), as displayplacer itself lists them once the display exists.
  local vmode="" pmode="" after
  if [[ -n "$vid" && -n "$phys" ]]; then
    after=$(displayplacer list 2>&1 || true)
    printf '%s\n' "$after" | awk -v id="$vid" '/Contextual screen id:/ {on = ($4 == id)} on && /mode [0-9]+:/' | head -8 || true
    vmode=$(printf '%s\n' "$after" | awk -v id="$vid" '/Contextual screen id:/ {on = ($4 == id)}
      on && /mode [0-9]+: res:1440x1100 .*scaling:on/ {sub(/:$/, "", $2); print $2; exit}' || true)
    pmode=$(printf '%s\n' "$after" | awk -v id="$phys" '/Contextual screen id:/ {on = ($4 == id)}
      on && /current mode/ {sub(/:$/, "", $2); print $2; exit}' || true)
  fi
  if [[ -n "$vmode" && -n "$pmode" ]] &&
    displayplacer "id:$vid mode:$vmode origin:(0,0) degree:0" "id:$phys mode:$pmode origin:(1440,0) degree:0"; then
    sleep 3
    echo "virtual HiDPI display $vid is the main display"
  else
    echo "virtual display: ${vid:-$(head -2 "$ids" 2>/dev/null | xargs || true)} mode ${vmode:-none}, physical mode ${pmode:-none}"
    stop_virtual_display
    virtual_display_pid=""
    big=$(printf '%s\n' "$list" | grep -E "mode [0-9]+: res:1920x1080" | head -1 | sed -E 's/^ *mode ([0-9]+):.*/\1/' || true)
    [[ -z "$phys" || -z "$big" ]] || displayplacer "id:$phys mode:$big" || true
    sleep 3
  fi
  echo "display: $(system_profiler SPDisplaysDataType 2>/dev/null | grep -E 'Resolution|UI Looks like|Main Display' | head -6 | xargs || true)"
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

case "$WHAT" in
  all) viewer_ios; viewer_tv; viewer_mac; studio_ios; studio_mac ;;
  viewer-ios) viewer_ios ;;
  viewer-tv) viewer_tv ;;
  viewer-mac) viewer_mac ;;
  studio-ios) studio_ios ;;
  studio-mac) studio_mac ;;
  *) echo "usage: $0 [all|viewer-ios|viewer-tv|viewer-mac|studio-ios|studio-mac] [out-dir]" >&2; exit 2 ;;
esac
find "$OUT" -name "*.png" | sort
((filing_failed == 0)) || { echo "::error::some frames failed filing (see the errors above)" >&2; exit 1; }
