#!/usr/bin/env bash
# Opens an app the way a person does: scripts/launch_check.sh <scheme>
#   <scheme>  ViewerIOS | StudioIOS | ViewerTV | ViewerMac | StudioMac
# The UI tests run the Debug build, most of them on fixtures, so the optimised build and the live start-up code
# (keychain, downloads, background tasks, pushes, crash reports) ran for the first time at App Review, which refused
# the iPhone app for crashing at launch (2026-12-24). This builds the QA configuration (optimised like Release, on the
# QA hosts, never production) and opens it with no launch arguments: a first run, a trip to the background and back,
# and a second run. The app must stay alive all through; a crash report is printed when it does not.
set -euo pipefail
cd "$(dirname "$0")/.."

SCHEME="${1:?ViewerIOS|StudioIOS|ViewerTV|ViewerMac|StudioMac}"
IOS_OS="${AUN_IOS_SIM_OS:-27.2}"
# shellcheck source=scripts/simulator-runtime.sh
source scripts/simulator-runtime.sh
DERIVED="${AUN_DERIVED_DATA:-build/DerivedData}"
REPORTS="$HOME/Library/Logs/DiagnosticReports"
STAY="${AUN_LAUNCH_SECONDS:-30}"
COMMON=(-workspace AlUmmahNow.xcworkspace -derivedDataPath "$DERIVED" -configuration QA -scheme "$SCHEME"
        -skipPackagePluginValidation -skipMacroValidation
        CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= AUN_ENTITLEMENTS_VARIANT=.debug)
START=$(mktemp)

crashed() { # what
  echo "::error title=$SCHEME stopped::$SCHEME did not stay open: $1"
  sleep 15 # the crash report is written after the app is gone
  find "$REPORTS" -name "$SCHEME*.ips" -newer "$START" -print0 2>/dev/null | while IFS= read -r -d '' report; do
    python3 -B scripts/crash_summary.py "$report"
  done
  exit 1
}
alive() { # pid what
  local waited=0
  while ((waited < STAY)); do
    sleep 5
    waited=$((waited + 5))
    kill -0 "$1" 2>/dev/null || crashed "$2, after at most ${waited} s"
  done
  echo "$SCHEME: $2, still open after ${STAY} s"
}

opened() { # udid bundle: the pid of the app, once it is told to open
  bounded 180 xcrun simctl launch "$1" "$2" | awk '{print $NF}'
}
simulator() { # device platform version home-app [udid]
  local udid bundle app pid back again
  udid="${5:-$(settled "$1" "$2" "$3")}"
  bounded 600 xcrun simctl bootstatus "$udid" -b >/dev/null
  app=$(find "$DERIVED/Build/Products" -maxdepth 2 -path "*simulator*" -name "$SCHEME.app" | head -1)
  bundle=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Info.plist")
  echo "== $SCHEME on $1, $2 $3"
  xcrun simctl uninstall "$udid" "$bundle" 2>/dev/null || true
  xcrun simctl install "$udid" "$app"
  pid=$(opened "$udid" "$bundle") || crashed "it could not be opened on $1"
  alive "$pid" "first run on $1"
  xcrun simctl launch "$udid" "$4" >/dev/null
  sleep 10
  back=$(opened "$udid" "$bundle") || crashed "it could not be opened again on $1"
  [[ "$back" == "$pid" ]] || crashed "in the background on $1"
  alive "$back" "back from the background on $1"
  xcrun simctl terminate "$udid" "$bundle"
  again=$(opened "$udid" "$bundle") || crashed "it could not be opened a second time on $1"
  alive "$again" "second run on $1"
  xcrun simctl terminate "$udid" "$bundle"
}

mac() {
  local app run pid
  app=$(find "$DERIVED/Build/Products/QA" -maxdepth 1 -name "$SCHEME.app" | head -1)
  for run in first second; do
    "$app/Contents/MacOS/$SCHEME" >/dev/null 2>&1 &
    pid=$!
    alive "$pid" "$run run"
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
}

case "$SCHEME" in
  ViewerIOS | StudioIOS) DEST="generic/platform=iOS Simulator" ;;
  ViewerTV) DEST="generic/platform=tvOS Simulator" ;;
  ViewerMac | StudioMac) DEST="platform=macOS" ;;
  *) echo "usage: $0 ViewerIOS|StudioIOS|ViewerTV|ViewerMac|StudioMac" >&2; exit 2 ;;
esac
xcodebuild build "${COMMON[@]}" -destination "$DEST" ARCHS=arm64
case "$SCHEME" in
  ViewerIOS | StudioIOS)
    simulator "iPhone 17" iOS "$IOS_OS" com.apple.Preferences
    simulator "iPad Pro 11-inch (M5)" iOS "$IOS_OS" com.apple.Preferences
    ;;
  ViewerTV)
    resolve_tv
    simulator "Apple TV" tvOS "$tv_version" com.apple.TVSettings "$tv_udid"
    ;;
  *) mac ;;
esac
