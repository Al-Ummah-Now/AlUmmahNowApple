#!/usr/bin/env bash
# One entry point shared by CI and local runs:
# scripts/ci.sh lint|brand <id>|ios|ios-flows|ios-remaining|ios-clip|ipad|tvos|mac|studio|studio-ios-flows|studio-ios-screens|studio-ios-remaining|studio-mac|studio-widgets|admin-widgets|admin|admin-ipad|admin-mac|diagnostics-record|frames <test class>|live-qa-build|live-qa [studio|viewer|all]|boot <job>
set -euo pipefail
cd "$(dirname "$0")/.."

IOS_OS="${AUN_IOS_SIM_OS:-27.0}"
source scripts/simulator-runtime.sh
DERIVED="${AUN_DERIVED_DATA:-build/DerivedData}"
COMMON=(-workspace AlUmmahNow.xcworkspace -derivedDataPath "$DERIVED" -configuration Debug
        -skipPackagePluginValidation -skipMacroValidation)
# With the package checkouts restored from the CI cache (keyed by Package.resolved), never ask the remotes again: on
# 2026-12-17 runners with slow networks spent 55-74 minutes in "Resolve Package Graph" with every checkout present.
if [[ -d "$DERIVED/SourcePackages/checkouts" ]]; then
  COMMON+=(-skipPackageUpdates -onlyUsePackageVersionsFromResolvedFile)
fi
UNSIGNED=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
# Ad hoc Mac builds drop Associated Domains: macOS kills an app claiming it without a provisioning profile.
ADHOC=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= AUN_ENTITLEMENTS_VARIANT=.debug)
# Every app this job built is named as the app in the menu bar, Info.plist and InfoPlist.strings, never the target.
# A simulator job that tests a prebuilt plan has its apps beside the .xctestrun, not in DerivedData.
check_names() {
  local products="$DERIVED/Build/Products"
  if [[ -n "${AUN_TEST_XCTESTRUN:-}" ]]; then products=$(dirname "$AUN_TEST_XCTESTRUN"); fi
  python3 scripts/check_app_names.py "$products"
}
# The main repository's proxy for slow and broken internet lines (scripts/slow-line there), for SlowLineTests: the five
# lines of the upload rules, each before its own port, 20 times faster and shorter. It ends with this job.
SLOW_LINE_COMMIT=701aff698e53ba7063c2213dde1f9d7c7c89d542
slow_lines() {
  local scale="${AUN_SLOW_LINE_SCALE:-20}" folder="$PWD/build/slow-line" port
  mkdir -p "$folder"
  rm -f "$folder/report.txt"
  slow_line_pids=()
  trap 'kill "${slow_line_pids[@]}" 2>/dev/null || true' EXIT
  curl -fsSL --retry 5 -o "$folder/slow-line.mjs" \
    "https://raw.githubusercontent.com/Al-Ummah-Now/AlUmmahNow/$SLOW_LINE_COMMIT/scripts/slow-line/slow-line.mjs"
  start_line() {
    port=$1; shift
    node "$folder/slow-line.mjs" --port "$port" --control "$((port + 1))" --target "127.0.0.1:$((port + 2))" \
      --scale "$scale" "$@" >"$folder/$port.log" 2>&1 &
    slow_line_pids+=("$!")
    curl --retry 20 --retry-connrefused --retry-delay 1 -fsS "http://127.0.0.1:$((port + 1))/stats" >/dev/null
  }
  start_line 9400 --line very-slow
  start_line 9410 --line slow-broken
  start_line 9420 --line slow-broken --cut-mode silent
  start_line 9430 --line comes-and-goes
  start_line 9440 --line good
  export TEST_RUNNER_AUN_SLOW_LINE_SCALE="$scale" TEST_RUNNER_AUN_SLOW_LINE_REPORT="$folder/report.txt"
}
IPHONE="iPhone 17"
IPAD="iPad Pro 11-inch (M5)"

# Freshly booted simulators run system work for several minutes; on a 3-vCPU runner that starved the Admin app's main
# thread for 25-30 s (and failed launches outright) on the first UI tests of a pass. Boot early, test once settled.
boot_early() { # name [platform version]
  dyld_cache "${2:-iOS}" "${3:-$IOS_OS}"
  local udid; udid=$(sim_udid "$@"); xcrun simctl boot "$udid" 2>/dev/null || true; echo "$udid"
  if [[ -n "${AUN_TEST_XCTESTRUN:-}" ]]; then quiet "$udid"; fi
}
# A simulator that has just booted can still be unknown to xcodebuild ("tvOS Simulator (null) doesn't match", "Unable
# to find a destination matching"). Wait until the scheme lists it, for up to two minutes.
listed() { # scheme udid
  local waited=0
  until xcodebuild -showdestinations "${COMMON[@]}" -scheme "$1" 2>/dev/null | grep -q "id:$2"; do
    ((waited >= 120)) && { echo "warning: $2 is still not a destination of $1 after ${waited} s" >&2; return 0; }
    sleep 10
    waited=$((waited + 10))
  done
}

# Simulator UI tests under a watchdog. The iOS 27.0 simulator can wedge mid-run on a slow runner: launches go from 2 s
# to over a minute, then a screenshot times out, the next launch gets no "launch progress", and xcodebuild writes
# nothing until the step limit (2026-12-16, run 49910735178: 48 silent minutes). A run that
# writes nothing for STALL_LIMIT seconds (over the 600 s test allowance) is stopped. When the log shows only simulator
# failures (scripts/sim_stall.py), the tests that did not pass run once more, after a reboot if it no longer
# answers. A test that failed any other way keeps the job red.
STALL_LIMIT="${AUN_STALL_LIMIT:-720}"
# A hung test fails after its allowance (with a hang report) instead of running into the watchdog.
UI_TIMEOUTS=(-test-timeouts-enabled YES -maximum-test-execution-time-allowance 600)
# When sim_evidence looks at a hanging simulator. Never at the first sign: a look during a hang takes the time the simulator
# needs, and 4 of 5 such tests then failed (2026-12-30). In 84 jobs without a look, 80 tests asked a query again ("(retry 1)")
# and 53 of them passed: after 60 s of silence only 2 of 22 still did. Without that sign a query gives up after 80 s, and
# 70 s of silence was rare: 4 of 5,080 tests, of which 3 failed.
SLOW_AFTER="${AUN_SLOW_AFTER:-60}"
QUIET_AFTER="${AUN_QUIET_AFTER:-70}"
SLOW_SIGN='\(retry [0-9]+\)$|idle notification not received|Failed to get launch progress'
POLL="${AUN_WATCH_POLL:-10}"
# After a run of ui_test: the simulator's log around each look, the whole xcodebuild log, and by name the tests that failed,
# which the second run can turn green.
keep_evidence() { # log pid-of-the-last-look
  [[ -n "${AUN_SIM_EVIDENCE:-}" && -n "${udid:-}" ]] || return 0
  local failed
  if [[ -n "$2" ]]; then wait "$2" || true; sim_evidence_logs "$udid"; fi
  failed=$(grep -oE "Test Case '[^']+' failed \([0-9.]+ seconds\)" "$1" | sort -u || true)
  [[ -n "$failed" || -d "$AUN_SIM_EVIDENCE" ]] || return 0
  mkdir -p "$AUN_SIM_EVIDENCE"
  gzip -c "$1" >"$AUN_SIM_EVIDENCE/xcodebuild-$(date -u +%H%M%S).log.gz" || true
  [[ -n "$failed" ]] || return 0
  while IFS= read -r line; do echo "::warning title=Failed at least once::$line"; done <<<"$failed"
  # The result bundle has the failed try's own screenshots, so CI uploads it even when the job passes.
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then echo "failed_once=true" >>"$GITHUB_OUTPUT"; fi
}
watched_xcodebuild() { # log xcodebuild-args... ; returns xcodebuild's status, 124 when it stalled
  local log=$1 pid tail_pid last_write idle status=0 next_sample=$((SECONDS + 600))
  local looks=0 look_pid="" next_look=0 seen=0 lines last sign="" name
  shift
  : >"$log"
  xcodebuild "$@" >"$log" 2>&1 &
  pid=$!
  tail -n +1 -f "$log" &
  tail_pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    sleep "$POLL"
    # On CI, name what uses the CPU every 10 minutes: some runners built and tested several times slower than others
    # (2026-12-17), and the log is all that is left of them.
    if [[ -n "${CI:-}" ]] && ((SECONDS >= next_sample)); then
      echo "Load $(sysctl -n vm.loadavg) at $(date -u +%T) UTC; busiest processes:"
      next_sample=$((SECONDS + 600))
      busiest 7
    fi
    last_write=$(stat -f %m "$log")
    idle=$(( $(date +%s) - last_write ))
    # At most four looks in a run, two minutes apart: `udid` is ui_test's, no other caller has one.
    if [[ -n "${AUN_SIM_EVIDENCE:-}" && -n "${udid:-}" ]]; then
      lines=$(($(wc -l <"$log")))
      # The last sign since the test began or ended, if any.
      last=$(sed -n "$((seen + 1)),${lines}p" "$log" | grep -E "$SLOW_SIGN|^Test Case " | tail -1 || true)
      seen=$lines
      if [[ "$last" == "Test Case "* ]]; then sign=""; elif [[ -n "$last" ]]; then sign=$(sed 's/^ *t = *[0-9.]*s *//' <<<"$last")", "; fi
      if ((idle >= (${#sign} > 0 ? SLOW_AFTER : QUIET_AFTER) && looks < 4 && SECONDS >= next_look)) \
        && ! { [[ -n "$look_pid" ]] && kill -0 "$look_pid" 2>/dev/null; }; then
        looks=$((looks + 1))
        next_look=$((SECONDS + ${AUN_LOOK_EVERY:-120}))
        name=$(grep -oE "Test Case '[^']+' started" "$log" | tail -1 | sed -E "s/.* ([A-Za-z0-9_]+)\]'.*/\1/" || true)
        sim_evidence "$udid" "${name:-Before the first test}: ${sign}silent for ${idle} s" &
        look_pid=$!
      fi
    fi
    if ((idle >= STALL_LIMIT)); then
      echo "::warning::xcodebuild wrote nothing for ${idle} s during build or test; stopping it"
      echo "Busiest processes:"; busiest 14
      kill -TERM "$pid" 2>/dev/null || true
      sleep 20
      kill -KILL "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      sleep 1; kill "$tail_pid" 2>/dev/null || true
      keep_evidence "$log" "$look_pid"
      return 124
    fi
  done
  wait "$pid" || status=$?
  sleep 1; kill "$tail_pid" 2>/dev/null || true
  keep_evidence "$log" "$look_pid"
  return "$status"
}
# A CI job tests a prebuilt plan (AUN_TEST_XCTESTRUN) and also gives a test that failed one more run, in a fresh process: a
# launch or a UI query can time out on a slow runner. xcodebuild's own -retry-tests-on-failure ran every test a second time
# for one that failed, half an hour on the iPad (2026-12-29, run 52617087404). A test that fails twice keeps the job red,
# and so does a run that failed with every test passed.
ui_test() { # udid xcodebuild-command-and-args... (RESULT_BUNDLE: the -resultBundlePath in them, if any)
  local udid=$1 status=0 first stalled=() skips=() name
  shift
  local log
  log=$(mktemp -t aun-ui-test)
  watched_xcodebuild "$log" "$@" || status=$?
  ((status == 0)) && return 0
  ((status == 124)) && stalled=(--stalled)
  if python3 -B scripts/sim_stall.py verdict "$log" ${stalled[@]+"${stalled[@]}"}; then
    echo "::warning::The simulator stopped answering (not a test failure); running the tests that did not pass once more"
  elif [[ -n "${AUN_TEST_XCTESTRUN:-}" ]]; then
    echo "::warning::Not every test passed; running those that did not once more"
  else
    return "$status"
  fi
  # A simulator that has just booted keeps the Mac busy for up to half an hour, and the second run then met the same
  # timeouts (2026-12-30: 3 of 3 iPad jobs). So only one that no longer answers is rebooted.
  if ((status != 124)) && answers "$udid"; then
    echo "The simulator still answers: not rebooted"
  else
    echo "The simulator no longer answers: rebooting it"
    bounded 120 xcrun simctl shutdown "$udid" 2>/dev/null || true
    bounded 120 xcrun simctl boot "$udid" 2>/dev/null || true
    bounded 600 xcrun simctl bootstatus "$udid" -b >/dev/null || true
    calm
  fi
  while IFS= read -r name; do [[ -n "$name" ]] && skips+=("-skip-testing:$name"); done \
    < <(python3 -B scripts/sim_stall.py passed "$log")
  first=$status
  status=0
  # xcodebuild refuses a result bundle path that exists; keep the first run's bundle (uploaded on failure) beside it.
  if [[ -n "${RESULT_BUNDLE:-}" && -e "$RESULT_BUNDLE" ]]; then mv "$RESULT_BUNDLE" "${RESULT_BUNDLE%.xcresult}-first.xcresult"; fi
  watched_xcodebuild "$log.retry" "$@" ${skips[@]+"${skips[@]}"} || status=$?
  ((status == 0)) || return "$status"
  # Green only when the second run made up for the first: with every test passed there is nothing left to run.
  python3 -B scripts/sim_stall.py explained "$log" "$log.retry" && return 0
  echo "::error::The first run failed ($first) and the second did not make up for it"
  return "$first"
}

# CI provides an already built test plan. Keep the workspace entry point for local runs.
run_ios_tests() { # scheme destination [test filters]
  local scheme="$1" udid="$2"
  shift 2
  local command=(test "${COMMON[@]}" -scheme "$scheme" "${UNSIGNED[@]}")
  RESULT_BUNDLE=""
  if [[ -n "${AUN_TEST_XCTESTRUN:-}" ]]; then
    [[ -f "$AUN_TEST_XCTESTRUN" ]] || return 1
    mkdir -p "$DERIVED/Logs/Test"
    RESULT_BUNDLE="$DERIVED/Logs/Test/$scheme.xcresult"
    command=(test-without-building -xctestrun "$AUN_TEST_XCTESTRUN" -resultBundlePath "$RESULT_BUNDLE")
    calm
  fi
  ui_test "$udid" "${command[@]}" -destination "platform=iOS Simulator,id=$udid" \
    -parallel-testing-enabled NO -collect-test-diagnostics never "${UI_TIMEOUTS[@]}" "$@"
}

# The schemes a live QA run needs.
live_qa_schemes() { # studio|viewer|all
  case "$1" in
    studio) echo StudioIOS ;;
    viewer) echo ViewerIOS ;;
    all) echo StudioIOS ViewerIOS ;;
    *) echo "usage: $0 live-qa-build [studio|viewer|all]" >&2; return 2 ;;
  esac
}

# Each selected class runs on one runner. Its complement includes every remaining test, including new classes.
split_ios_scheme() {
  local scheme=$1 selection=$2 class
  shift 2
  local filters=()
  for class in "$@"; do filters+=("-${selection}-testing:${scheme}UITests/$class"); done
  local udid
  udid=$(settled "$IPHONE") || return
  run_ios_tests "$scheme" "$udid" "${filters[@]}"
}

case "${1:-}" in
  lint)
    "${SWIFTLINT:-swiftlint}" lint --strict --quiet
    find Apps Packages UITests -name "*.swift" -not -name Package.swift -not -path "*/.build/*" -print0 | xargs -0 xcrun swift-format lint --strict
    ;;
  ios)
    "$0" ios-flows
    "$0" ios-remaining
    "$0" ios-clip
    ;;
  ios-flows | ios-remaining)
    selection=skip
    if [[ "$1" == ios-flows ]]; then selection=only; fi
    split_ios_scheme ViewerIOS "$selection" ViewerFlowTests DiagnosticsSnapshotTests
    check_names
    ;;
  ios-clip)
    # Archives the iPhone viewer as a release does up to the export (scripts/release.sh): unsigned for device arm64, then
    # ad hoc signed with its entitlements. The App Clip must be inside, tied to the app, with its version and within the
    # size limit (E22-D8). The team is made up; ad hoc signing needs no account.
    ARCHIVE="$DERIVED/ViewerIOS-clip.xcarchive"
    rm -rf "$ARCHIVE" "$ARCHIVE.entitlements"
    RELEASE=("${COMMON[@]/#Debug/Release}" -scheme ViewerIOS -destination "generic/platform=iOS"
             DEVELOPMENT_TEAM=ABCDE12345 MARKETING_VERSION=1.2.3 CURRENT_PROJECT_VERSION=1020300)
    xcodebuild archive "${RELEASE[@]}" -archivePath "$ARCHIVE" "${UNSIGNED[@]}" -quiet
    python3 scripts/adhoc_sign_archive.py "$ARCHIVE" "${RELEASE[@]}"
    python3 scripts/check_app_clip.py --signed "$ARCHIVE/Products/Applications/ViewerIOS.app"
    python3 scripts/check_app_names.py "$ARCHIVE/Products"
    python3 scripts/check_app_names.py "$ARCHIVE/Products/Applications/ViewerIOS.app"
    ;;
  studio-widgets | admin-widgets)
    # Archives the apps with widgets as a release does up to the export, with the widget extension inside, in the app's group
    # and with its version; then takes it out again, as a release does when Apple has no App Group for it
    # (scripts/release-export.sh).
    SCHEMES=(StudioIOS StudioMac)
    if [[ "$1" == admin-widgets ]]; then SCHEMES=(AdminIOS AdminMac); fi
    for SCHEME in "${SCHEMES[@]}"; do
      ARCHIVE="$DERIVED/$SCHEME-widgets.xcarchive"
      APP="$ARCHIVE/Products/Applications/$SCHEME.app"
      PLATFORM=iOS
      if [[ "$SCHEME" == *Mac ]]; then PLATFORM=macOS; fi
      rm -rf "$ARCHIVE" "$ARCHIVE.entitlements"
      RELEASE=("${COMMON[@]/#Debug/Release}" -scheme "$SCHEME" -destination "generic/platform=$PLATFORM"
               DEVELOPMENT_TEAM=ABCDE12345 MARKETING_VERSION=1.2.3 CURRENT_PROJECT_VERSION=1020300)
      xcodebuild archive "${RELEASE[@]}" -archivePath "$ARCHIVE" "${UNSIGNED[@]}" -quiet
      python3 scripts/adhoc_sign_archive.py "$ARCHIVE" "${RELEASE[@]}"
      python3 scripts/check_widgets.py --signed "$APP"
      codesign --verify --deep --strict "$APP"
      python3 scripts/check_app_names.py "$ARCHIVE/Products"
      python3 scripts/check_widgets.py --remove "$APP"
      python3 scripts/adhoc_sign_archive.py --without-app-groups "$ARCHIVE" "${RELEASE[@]}"
      python3 scripts/check_widgets.py --absent "$APP"
      codesign --verify --deep --strict "$APP"
      rm -rf "$ARCHIVE"
    done
    ;;
  diagnostics-record)
    UDID=$(settled "$IPHONE")
    mkdir -p build/diagnostics
    for scheme in ViewerIOS StudioIOS AdminIOS; do
      TEST_RUNNER_AUN_RECORD_DIAGNOSTICS=1 xcodebuild test "${COMMON[@]}" -scheme "$scheme" \
        -destination "platform=iOS Simulator,id=$UDID" "${UNSIGNED[@]}" \
        -parallel-testing-enabled NO -collect-test-diagnostics never \
        -only-testing:"${scheme}UITests/DiagnosticsSnapshotTests" -resultBundlePath "build/diagnostics/$scheme.xcresult"
    done
    ;;
  ipad)
    UDID=$(settled "$IPAD")
    run_ios_tests ViewerIOS "$UDID" -only-testing:ViewerIOSUITests
    ;;
  tvos)
    if [[ -z "${AUN_TVOS_UDID:-}" ]]; then resolve_tv; else tv_udid="$AUN_TVOS_UDID"; fi
    UDID="$tv_udid"
    bounded 600 xcrun simctl bootstatus "$UDID" -b
    listed ViewerTV "$UDID"
    xcodebuild test "${COMMON[@]}" -scheme ViewerTV -parallel-testing-enabled NO \
      -destination "platform=tvOS Simulator,id=$UDID" "${UNSIGNED[@]}"
    check_names
    ;;
  mac)
    slow_lines
    xcodebuild test "${COMMON[@]}" -scheme ViewerMac -destination "platform=macOS" "${ADHOC[@]}"
    cat "$TEST_RUNNER_AUN_SLOW_LINE_REPORT"
    check_names
    # Archives the app as a release does up to the export, with Push Notifications, then without, as a release does when
    # Apple has not turned them on for its app ID (settle_push in scripts/release-export.sh).
    ARCHIVE="$DERIVED/ViewerMac-push.xcarchive"
    APP="$ARCHIVE/Products/Applications/ViewerMac.app"
    rm -rf "$ARCHIVE" "$ARCHIVE.entitlements"
    RELEASE=("${COMMON[@]/#Debug/Release}" -scheme ViewerMac -destination "generic/platform=macOS"
             DEVELOPMENT_TEAM=ABCDE12345 MARKETING_VERSION=1.2.3 CURRENT_PROJECT_VERSION=1020300)
    xcodebuild archive "${RELEASE[@]}" -archivePath "$ARCHIVE" "${UNSIGNED[@]}" -quiet
    python3 scripts/adhoc_sign_archive.py "$ARCHIVE" "${RELEASE[@]}"
    codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q aps-environment
    python3 scripts/adhoc_sign_archive.py --without-push "$ARCHIVE" "${RELEASE[@]}"
    codesign --verify --deep --strict "$APP"
    if codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q aps-environment; then
      echo "ViewerMac kept Push Notifications"; exit 1
    fi
    rm -rf "$ARCHIVE"
    ;;
  brand)
    # Compiles one brand's Viewer and Studio apps as a release build does (QA configuration, unsigned) and checks that
    # they carry that brand only: scripts/ci.sh brand <id>. Leaves the project generated for that brand.
    BRAND="${2:?a brand: a folder in brands/}"
    AUN_BRAND="$BRAND" scripts/generate.sh --quiet
    rm -rf "$DERIVED/Build/Products/QA" "$DERIVED"/Build/Products/QA-*
    RELEASE=("${COMMON[@]/#Debug/QA}")
    for target in "ViewerIOS iOS" "ViewerTV tvOS" "ViewerMac macOS" "StudioIOS iOS" "StudioMac macOS" "ViewerClip iOS"; do
      read -r scheme system <<< "$target"
      echo "== $BRAND: $scheme"
      xcodebuild build "${RELEASE[@]}" -scheme "$scheme" -destination "generic/platform=$system" \
        "${UNSIGNED[@]}" -quiet
    done
    python3 scripts/brands.py check-app "$BRAND" "$DERIVED/Build/Products" QA
    python3 scripts/check_app_clip.py "$DERIVED/Build/Products/QA-iphoneos/ViewerIOS.app"
    check_names
    ;;
  studio)
    "$0" studio-ios-flows
    "$0" studio-ios-screens
    "$0" studio-ios-remaining
    "$0" studio-mac
    ;;
  studio-ios-flows | studio-ios-screens | studio-ios-remaining)
    # Three runners. The last one takes every class the first two do not name.
    flows=(StudioSignInTests StudioManageTests StudioUploadTests)
    screens=(DiagnosticsSnapshotTests StudioTeamUITests StudioAccountStateTests StudioGoLiveTests)
    case "$1" in
      studio-ios-flows) split_ios_scheme StudioIOS only "${flows[@]}" ;;
      studio-ios-screens) split_ios_scheme StudioIOS only "${screens[@]}" ;;
      *) split_ios_scheme StudioIOS skip "${flows[@]}" "${screens[@]}" ;;
    esac
    check_names
    # Shut down the iOS simulator before Mac UI tests so simulator daemons (e.g. MobileCal) cannot crash and pop a
    # system alert over the Mac window.
    xcrun simctl shutdown "$(found "$IPHONE")" 2>/dev/null || true
    ;;
  studio-mac)
    if [[ -n "${CI:-}" ]]; then killall UserNotificationCenter 2>/dev/null || true; fi
    # A UI test that hangs fails after its allowance (with a hang report) instead of using up the job.
    xcodebuild test "${COMMON[@]}" -scheme StudioMac -destination "platform=macOS" \
      -test-timeouts-enabled YES -default-test-execution-time-allowance 600 -maximum-test-execution-time-allowance 900 \
      "${ADHOC[@]}"
    check_names
    ;;
  boot)
    # CI runs this first, so the simulator settles while the job installs tools and builds.
    case "${2:-}" in
      ios | ios-flows | ios-remaining | studio | studio-ios-flows | studio-ios-screens | studio-ios-remaining | admin | live-qa) boot_early "$IPHONE" ;;
      ipad | admin-ipad) boot_early "$IPAD" ;;
      # The tvOS lane booted cold when its tests started, without its runtime's dyld cache: the UI test runner and
      # the unit test host died mid-test (TVFocusTests, PlaylistSuggestionsModelTests) and the destination was unknown.
      tvos)
        resolve_tv
        dyld_cache tvOS "$tv_version"
        bounded 600 xcrun simctl bootstatus "$tv_udid" -b
        if [[ -n "${GITHUB_ENV:-}" ]]; then echo "AUN_TVOS_UDID=$tv_udid" >> "$GITHUB_ENV"; fi
        ;;
      *) echo "boot: nothing to boot early for ${2:-}" ;;
    esac
    ;;
  admin)
    # The Admin app on fixtures (no network, no pushes, no AI): unit tests and UI flows on iPhone. iPad: admin-ipad.
    UDID=$(settled "$IPHONE")
    run_ios_tests AdminIOS "$UDID"
    check_names
    ;;
  admin-ipad)
    UDID=$(settled "$IPAD")
    run_ios_tests AdminIOS "$UDID" -only-testing:AdminIOSUITests
    ;;
  admin-mac)
    xcodebuild test "${COMMON[@]}" -scheme AdminMac -destination "platform=macOS" "${ADHOC[@]}"
    check_names
    ;;
  live-qa-build)
    # Build the live QA apps and tests before the private test step, in public: no QA secret is set here, and a slow
    # or stuck build is visible in the job log with its own limit. On 2026-12-19 (run 50500895955) the build ran
    # inside the private 30-minute step and no test had started when it timed out.
    # Only for the runner's own processor, as build-ios-tests.sh: it compiled everything twice, and the viewer's build
    # ran out of its 30 minutes on 2026-12-31 (run 52864895389).
    schemes=$(live_qa_schemes "${2:-all}")
    for scheme in $schemes; do
      echo "Live QA build: $scheme ($(date -u +%T) UTC)"
      status=0
      watched_xcodebuild "$(mktemp -t aun-live-qa-build)" build-for-testing "${COMMON[@]}" -scheme "$scheme" \
        -destination "generic/platform=iOS Simulator" ARCHS="$(uname -m)" "${ADHOC[@]}" || status=$?
      if ((status == 124)); then echo "::error::The live QA build of $scheme wrote nothing for $STALL_LIMIT s and was stopped."; fi
      if ((status != 0)); then exit "$status"; fi
      echo "Live QA build: $scheme done ($(date -u +%T) UTC)"
    done
    ;;
  live-qa)
    # Real sign-in, upload and manage against auth.qa and videos.api.qa, as the QA creator, then the viewer's sign-in. Signed to run locally
    # (ad hoc), because the Keychain needs entitlements. Keep the same simulator and session through sign-in,
    # upload, and manage. The last test cleans up the uploads and signs out. Built by live-qa-build first.
    : "${AUN_QA_EMAIL:?}" "${AUN_QA_PASSWORD:?}"
    export TEST_RUNNER_AUN_LIVE_QA=1 TEST_RUNNER_AUN_QA_EMAIL="$AUN_QA_EMAIL"
    export TEST_RUNNER_AUN_QA_PASSWORD="$AUN_QA_PASSWORD"
    # Public status: fixed words, stage names and minutes only, never test output. The workflow prints it.
    STATUS="${AUN_LIVE_QA_STATUS:-/dev/null}"
    UDID=$(settled "$IPHONE") || { echo "simulator: the iPhone did not boot" >>"$STATUS"; exit 1; }
    # Xcode may rotate its default bundles. Keep one explicit private result per stage for the report.
    RESULTS="${AUN_LIVE_QA_RESULTS:-$DERIVED/LiveQAResults/$(uuidgen)}"
    mkdir -p "$RESULTS"
    # Studio stages share the simulator, sign-in and upload title. Viewer has its own client and session.
    case "${2:-all}" in
      studio) stages=(LiveQASignInTests LiveQAUploadTests LiveQAManageTests) ;;
      viewer) stages=(LiveQAViewerSignInTests) ;;
      all) stages=(LiveQASignInTests LiveQAUploadTests LiveQAManageTests LiveQAViewerSignInTests) ;;
      *) echo "usage: $0 live-qa [studio|viewer|all]" >&2; exit 2 ;;
    esac
    batch=$(uuidgen)
    export TEST_RUNNER_AUN_QA_UPLOAD_BATCH="${AUN_QA_UPLOAD_BATCH:-${batch:0:8}}"
    # Each test has 7 minutes, the two sign-in stages 10: on a cold CI simulator the first pass through the system
    # sign-in sheet took over 3 minutes (viewer: runs 49910735178, 50513737261; Studio ran out at the password field:
    # run 52116138520), which left no time for the one retry LiveQATestCase makes. A stage that writes nothing for 12 minutes is stuck outside a test (the
    # runner or the app never launched), where XCTest's allowance does not reach: stop it and say so, instead of
    # waiting for the step limit.
    STALL_LIMIT="${AUN_STALL_LIMIT:-720}"
    export TEST_RUNNER_AUN_EXPECT_TEST_UPLOADS=1
    for tests in "${stages[@]}"; do
      scheme=StudioIOS
      if [[ "$tests" == LiveQAViewerSignInTests ]]; then scheme=ViewerIOS; fi
      echo "Live QA stage: $tests"
      allowance=420
      if [[ "$tests" == LiveQA*SignInTests ]]; then allowance=600; fi
      export TEST_RUNNER_AUN_QA_ALLOWANCE=$allowance
      # Each stage is its own xcodebuild session, and the last stage left its app running in the foreground. The next
      # stage's first launch() then had to terminate an instance its own session never started, and on 2026-12-19
      # (run 50527156692) that launch failed at LiveQASignIn.swift's app.launch() with Studio still on screen. End
      # both apps here so every stage starts from a stopped app; the sign-in stays in the simulator's Keychain.
      for app in net.alummahnow.studio.qa net.alummahnow.viewer.qa; do
        xcrun simctl terminate "$UDID" "$app" 2>/dev/null || true
      done
      # As in the hermetic UI jobs, a test that failed runs once more, here on a restarted simulator: a slow or wedged
      # one shows an empty screen or never opens the app (run 52184162016), with QA answering all along. The sign-in
      # stays in its Keychain. A second failure stands, and the first one stays in the status and the report.
      skips=()
      for try in first second; do
        started=$SECONDS
        status=0
        watched_xcodebuild "$RESULTS/$tests-$try.log" test-without-building \
          "${COMMON[@]}" -scheme "$scheme" \
          "-only-testing:${scheme}UITests/$tests" ${skips[@]+"${skips[@]}"} -destination "platform=iOS Simulator,id=$UDID" \
          -parallel-testing-enabled NO -collect-test-diagnostics never \
          -test-timeouts-enabled YES -default-test-execution-time-allowance "$allowance" \
          -maximum-test-execution-time-allowance "$allowance" \
          -resultBundlePath "$RESULTS/$tests-$try.xcresult" || status=$?
        minutes=$(( (SECONDS - started + 59) / 60 ))
        if ((status == 124)); then
          echo "$tests: stalled, no output for $((STALL_LIMIT / 60)) minutes, stopped after $minutes min" >>"$STATUS"
        elif ((status != 0)); then
          echo "$tests: failed after $minutes min" >>"$STATUS"
        else
          echo "$tests: passed in $minutes min" >>"$STATUS"
          break
        fi
        [[ "$try" == first ]] || exit "$status"
        while IFS= read -r name; do [[ -n "$name" ]] && skips+=("-skip-testing:$name"); done \
          < <(python3 -B scripts/sim_stall.py passed "$RESULTS/$tests-$try.log")
        bounded 120 xcrun simctl shutdown "$UDID" 2>/dev/null || true
        bounded 120 xcrun simctl boot "$UDID" 2>/dev/null || true
        bounded 600 xcrun simctl bootstatus "$UDID" -b >/dev/null || true
        echo "$tests: running once more on a restarted simulator" >>"$STATUS"
      done
    done
    ;;
  viewer-frames)
    mkdir -p build/frames/viewer
    failed=0
    # One device (iphone, ipad or mac), or the iPhone and the Mac (all).
    target="${2:-all}"
    if [[ "$target" != mac ]]; then
      device=iphone
      [[ "$target" != ipad ]] || device=ipad
      if [[ "$device" == ipad ]]; then PHONE=$(found "$IPAD"); else PHONE=$(found "$IPHONE"); fi
      trap 'xcrun simctl shutdown "$PHONE" 2>/dev/null || true' EXIT
      for lang in en ar; do
        xcrun simctl shutdown "$PHONE" 2>/dev/null || true
        prefs="$HOME/Library/Developer/CoreSimulator/Devices/$PHONE/data/Library/Preferences/.GlobalPreferences.plist"
        mkdir -p "$(dirname "$prefs")"
        [[ -f "$prefs" ]] || plutil -create xml1 "$prefs"
        locale=en_US
        [[ "$lang" != ar ]] || locale='ar_SA@calendar=gregorian;numbers=arab'
        plutil -replace AppleLanguages -json "[\"$lang\"]" "$prefs"
        plutil -replace AppleLocale -string "$locale" "$prefs"
        xcrun simctl boot "$PHONE" 2>/dev/null || true
        bounded 600 xcrun simctl bootstatus "$PHONE" -b
        listed ViewerIOS "$PHONE"
        bundle="build/frames/viewer-$device-$lang.xcresult"
        export_dir="build/frames/viewer-$device-$lang-attachments"
        rm -rf "$bundle" "$export_dir"
        # The runner's simulator can stop answering accessibility queries for minutes ("Timed out while evaluating UI
        # query", actions/runner-images#15553), as in the test jobs: run a failed frames test once more in a fresh
        # process. Filing still needs every frame.
        TEST_RUNNER_AUN_REVIEW_SHOTS=1 TEST_RUNNER_AUN_SCREENSHOT_THEMES=dark,light \
          TEST_RUNNER_AUN_SCREENSHOT_LANGUAGES="$lang" xcodebuild test "${COMMON[@]}" -scheme ViewerIOS \
          -retry-tests-on-failure -test-iterations 2 -test-repetition-relaunch-enabled YES \
          -parallel-testing-enabled NO -collect-test-diagnostics never -destination "platform=iOS Simulator,id=$PHONE" \
          "${UNSIGNED[@]}" AUN_DISPLAY_SUFFIX= -only-testing:ViewerIOSUITests/ViewerReviewFrames \
          -resultBundlePath "$bundle" || failed=1
        if xcrun xcresulttool export attachments --path "$bundle" --output-path "$export_dir"; then
          python3 scripts/file-viewer-review-frames.py "$export_dir" build/frames/viewer "$device" "$lang" || failed=1
        else
          failed=1
        fi
      done
      xcrun simctl shutdown "$PHONE" 2>/dev/null || true
    fi

    if [[ "$target" == iphone || "$target" == ipad ]]; then exit "$failed"; fi

    if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
      source scripts/review-display.sh
      trap 'stop_virtual_display' EXIT
      hidpi_display required
    fi

    bundle=build/frames/viewer-mac.xcresult
    export_dir=build/frames/viewer-mac-attachments
    rm -rf "$bundle" "$export_dir"
    TEST_RUNNER_AUN_REVIEW_SHOTS=1 TEST_RUNNER_AUN_SCREENSHOT_THEMES=dark,light \
      TEST_RUNNER_AUN_SCREENSHOT_LANGUAGES=en,ar xcodebuild test "${COMMON[@]}" -scheme ViewerMac \
      -parallel-testing-enabled NO -collect-test-diagnostics never -destination 'platform=macOS' \
      "${ADHOC[@]}" AUN_DISPLAY_SUFFIX= -only-testing:ViewerMacUITests/ViewerReviewFrames -resultBundlePath "$bundle" || failed=1
    if xcrun xcresulttool export attachments --path "$bundle" --output-path "$export_dir"; then
      python3 scripts/file-viewer-review-frames.py "$export_dir" build/frames/viewer mac en ar || failed=1
    else
      failed=1
    fi
    exit "$failed"
    ;;
  frames)
    # Review frames from one StudioIOS UI test class (its frames test runs only with AUN_FRAME_THEMES), on the CI iPad
    # and then the CI iPhone, one simulator at a time, then on the Mac: build/frames/{ipad,iphone,mac}.xcresult.
    # A viewer class is named ViewerIOS/<class>.
    CLASS="${2:-}"
    case "$CLASS" in
      true|ViewerReviewFrames) exec "$0" viewer-frames "${AUN_FRAME_PLATFORM:-all}" ;;
      ViewerMacReviewFrames) exec "$0" viewer-frames mac ;;
      ViewerIOSReviewFrames) exec "$0" viewer-frames iphone ;;
    esac
    SCHEME=StudioIOS
    if [[ "$CLASS" == ViewerIOS/* ]]; then SCHEME=ViewerIOS; CLASS="${CLASS#ViewerIOS/}"; fi
    # The viewer's own frame classes (ViewerIdentityFrames, ViewerProfileFrames) run in the viewer scheme too.
    if [[ "$CLASS" == Viewer*Frames ]]; then SCHEME=ViewerIOS; fi
    [[ "$CLASS" =~ ^[A-Za-z0-9_]+$ ]] || { echo "frames: give a StudioIOS (or ViewerIOS/<class>) UI test class name" >&2; exit 2; }
    mkdir -p build/frames
    for device in ipad iphone; do
      [[ "${AUN_FRAME_PLATFORM:-all}" == all || "${AUN_FRAME_PLATFORM:-all}" == "$device" ]] || continue
      if [[ "$device" == ipad ]]; then UDID=$(settled "$IPAD"); else UDID=$(settled "$IPHONE"); fi
      rm -rf "build/frames/$device.xcresult"
      # The same status bar in every frame: full bars and battery. The clock is left live, so SpringBoard draws it in
      # Arabic-Indic digits in Arabic (simctl's --time would draw Latin digits in both languages).
      xcrun simctl status_bar "$UDID" override --dataNetwork wifi --wifiMode active --wifiBars 3 \
        --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
      TEST_RUNNER_AUN_FRAME_THEMES=dark,light xcodebuild test "${COMMON[@]}" -scheme "$SCHEME" \
        -parallel-testing-enabled NO -destination "platform=iOS Simulator,id=$UDID" "${UNSIGNED[@]}" \
        "-only-testing:${SCHEME}UITests/$CLASS" -resultBundlePath "build/frames/$device.xcresult"
      xcrun simctl shutdown "$UDID" 2>/dev/null || true
    done
    # The Mac has frames of its own when its UI tests have a class of the same name.
    MAC="${SCHEME%IOS}Mac"
    if [[ "${AUN_FRAME_PLATFORM:-all}" == all || "${AUN_FRAME_PLATFORM:-all}" == mac ]] &&
      { [[ "$MAC" == ViewerMac ]] || grep -rqw "class $CLASS" "UITests/$MAC"; }; then
      source scripts/review-display.sh
      trap stop_virtual_display EXIT
      hidpi_display
      TEST_RUNNER_AUN_FRAME_THEMES=dark,light xcodebuild test "${COMMON[@]}" -scheme "$MAC" \
        -parallel-testing-enabled NO -destination "platform=macOS" "${ADHOC[@]}" \
        "-only-testing:${MAC}UITests/$CLASS" -resultBundlePath build/frames/mac.xcresult
    fi
    ;;
  *) echo "usage: $0 lint|ios|ios-flows|ios-remaining|ios-clip|ipad|tvos|mac|studio|studio-ios-flows|studio-ios-screens|studio-ios-remaining|studio-mac|studio-widgets|admin-widgets|admin|admin-ipad|admin-mac|diagnostics-record|frames <test class>|live-qa-build|live-qa [studio|viewer|all]|boot <job>" >&2; exit 2 ;;
esac
