#!/usr/bin/env bash
# Opens an app the way a person does: scripts/launch_check.sh <scheme>
#   <scheme>  ViewerIOS | StudioIOS | ViewerTV | ViewerMac | StudioMac
# The UI tests run the Debug build, most of them on fixtures, so the optimised build and the live start-up code
# (keychain, downloads, background tasks, pushes, crash reports) ran for the first time at App Review, which refused
# the iPhone app for crashing at launch (2026-12-24). This builds the QA configuration (optimised like Release, on the
# QA hosts, never production) and opens it with no launch arguments: a first run, a trip to the background and back,
# and a second run. The viewer also opens Home and a video page with one of our ads, on fixtures: ads are off on QA, and
# their card is one more view on the same stack. The app must stay alive all through; a crash report is printed when it does not.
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
step() { echo "$(date -u +%T) UTC: $*"; }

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
  step "$SCHEME: $2, still open after ${STAY} s"
}

opened() { # udid bundle [arguments]: the pid of the app, once it is told to open
  bounded 180 xcrun simctl launch "$@" | awk '{print $NF}'
}
# simctl did not open the app: a crash when the app left a report, otherwise the simulator stopped answering (it did on
# the iPad on 2026-12-24), and the whole round starts again once on a fresh boot.
stuck() { # udid what
  sleep 15
  if [[ -n "$(find "$REPORTS" -name "$SCHEME*.ips" -newer "$START" 2>/dev/null)" ]]; then crashed "$2"; fi
  echo "::warning title=$SCHEME simulator::simctl did not answer ($2) and the app left no crash report"
  sim_evidence "$1" "$SCHEME, $2"
  sim_evidence_logs "$1"
  bounded 120 xcrun simctl shutdown "$1" >/dev/null 2>&1 || true
  return 75
}
simulator() { # device platform version home-app [udid]
  local status=0
  round "$@" || status=$?
  if ((status == 75)); then status=0; round "$@" || status=$?; fi
  if ((status != 0)); then
    echo "::error title=$SCHEME simulator::The simulator did not answer twice, so $SCHEME was not checked on $1"
    exit 1
  fi
}
with_ad() { # udid bundle what arguments
  local udid=$1 bundle=$2 what=$3 pid
  shift 3
  bounded 60 xcrun simctl terminate "$udid" "$bundle" || { stuck "$udid" "closing it before $what"; return; }
  pid=$(opened "$udid" "$bundle" -AUNUseFixtures YES -AUNFixturePlayable YES -AUNFixtureAds long "$@") \
    || { stuck "$udid" "opening $what"; return; }
  alive "$pid" "$what"
  # The picture says whether the card was really there.
  if [[ -n "${AUN_SIM_EVIDENCE:-}" ]]; then
    mkdir -p "$AUN_SIM_EVIDENCE"
    bounded 60 xcrun simctl io "$udid" screenshot "$AUN_SIM_EVIDENCE/${what// /-}.png" >/dev/null 2>&1 || true
  fi
}
round() { # as simulator
  local udid bundle app pid back again
  step "waiting for $1"
  udid="${5:-$(settled "$1" "$2" "$3")}"
  [[ -n "$udid" ]] || return 75
  bounded 600 xcrun simctl bootstatus "$udid" -b >/dev/null || { stuck "$udid" "booting $1"; return; }
  app=$(find "$DERIVED/Build/Products" -maxdepth 2 -path "*simulator*" -name "$SCHEME.app" | head -1)
  bundle=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Info.plist")
  echo "== $SCHEME on $1, $2 $3"
  step "removing an earlier copy"
  # Fails when the app was never installed, which is fine; a simulator that does not answer shows at the install.
  bounded 60 xcrun simctl uninstall "$udid" "$bundle" 2>/dev/null || true
  step "installing"
  bounded 180 xcrun simctl install "$udid" "$app" || { stuck "$udid" "installing on $1"; return; }
  pid=$(opened "$udid" "$bundle") || { stuck "$udid" "it could not be opened on $1"; return; }
  alive "$pid" "first run on $1"
  bounded 180 xcrun simctl launch "$udid" "$4" >/dev/null || { stuck "$udid" "opening another app on $1"; return; }
  sleep 10
  back=$(opened "$udid" "$bundle") || { stuck "$udid" "it could not be opened again on $1"; return; }
  # Another pid: it was not running any more
  [[ "$back" == "$pid" ]] || crashed "in the background on $1"
  alive "$back" "back from the background on $1"
  bounded 60 xcrun simctl terminate "$udid" "$bundle" || { stuck "$udid" "closing it on $1"; return; }
  again=$(opened "$udid" "$bundle") || { stuck "$udid" "it could not be opened a second time on $1"; return; }
  alive "$again" "second run on $1"
  if [[ "$SCHEME" == ViewerIOS ]]; then
    with_ad "$udid" "$bundle" "Home with an ad on $1" -AUNScrollTo home-hero+500 || return
    with_ad "$udid" "$bundle" "a video with an ad on $1" -AUNOpenVideo fixture-ads || return
  fi
  # Everything is proven by now, so a simulator that is slow to close the app does not start the round again.
  bounded 60 xcrun simctl terminate "$udid" "$bundle" || true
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
# An iPhone, iPad or Apple TV gives the main thread 1 MB of stack and a simulator 8 MB, so the crash App Review found
# (2026-12-24: the home hero ran out of stack) could not happen in a simulator. The simulator builds get 1 MB as well.
if [[ "$DEST" == generic/* ]]; then COMMON+=('OTHER_LDFLAGS=$(inherited) -Wl,-stack_size,0x100000'); fi
# The iPhone viewer builds in about 5 minutes. Twice on 2026-12-24 the iPhone check ran into the job's limit without a word.
step "building"
status=0
bounded 1800 xcodebuild build "${COMMON[@]}" -destination "$DEST" ARCHS=arm64 || status=$?
if ((status == 142)); then echo "::error title=$SCHEME build::The build did not finish in 30 minutes, so $SCHEME was not checked"; fi
if ((status != 0)); then exit "$status"; fi
step "built"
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
