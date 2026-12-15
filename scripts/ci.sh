#!/usr/bin/env bash
# One entry point shared by CI and local runs:
# scripts/ci.sh lint|ios|ipad|tvos|mac|studio|admin|admin-ipad|admin-mac|diagnostics-record|frames <test class>|live-qa|boot <job>
set -euo pipefail
cd "$(dirname "$0")/.."

IOS_OS="${AUN_IOS_SIM_OS:-27.0}"
TVOS_OS="${AUN_TVOS_SIM_OS:-27.0}"
DERIVED="${AUN_DERIVED_DATA:-build/DerivedData}"
COMMON=(-workspace AlUmmahNow.xcworkspace -derivedDataPath "$DERIVED" -configuration Debug
        -skipPackagePluginValidation -skipMacroValidation)
UNSIGNED=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
# Ad hoc Mac builds drop Associated Domains: macOS kills an app claiming it without a provisioning profile.
ADHOC=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= AUN_ENTITLEMENTS_VARIANT=.debug)
IPHONE="iPhone 17"
IPAD="iPad Pro 11-inch (M5)"

# Resolve an available simulator by device name, platform and runtime version.
sim_udid() {
  python3 - "$1" "${2:-iOS}" "${3:-$IOS_OS}" <<'PY'
import json, subprocess, sys
name, platform, version = sys.argv[1:]
runtimes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j", "runtimes"]))["runtimes"]
ids = [r["identifier"] for r in runtimes if r["identifier"].startswith(f"com.apple.CoreSimulator.SimRuntime.{platform}-") and r.get("version") == version and r.get("isAvailable", True)]
devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j", "devices", "available"]))["devices"]
for rid in ids:
    for d in devices.get(rid, []):
        if d["name"] == name:
            print(d["udid"]); sys.exit(0)
sys.exit(f"no {name} simulator on {platform} {version}")
PY
}

# Freshly booted simulators run system work for several minutes; on a 3-vCPU runner that starved the Admin app's main
# thread for 25-30 s (and failed launches outright) on the first UI tests of a pass. Boot early, test once settled.
boot_early() { dyld_cache; local udid; udid=$(sim_udid "$1"); xcrun simctl boot "$udid" 2>/dev/null || true; echo "$udid"; }
# Without the runtime's dyld shared cache every simulator process loads its frameworks one by one, which made app
# launches several times slower. Build it when the runner image lacks it (a no-op when it exists) and log which.
dyld_cache() {
  local runtime waited=0
  runtime=$(xcrun simctl list -j runtimes | python3 -c 'import json,sys; v=sys.argv[1]; print(next(r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r.get("version") == v))' "$IOS_OS")
  if compgen -G "/Library/Developer/CoreSimulator/Caches/dyld/*/$runtime.*" >/dev/null; then
    echo "dyld shared cache for $runtime: present"
    return
  fi
  echo "dyld shared cache for $runtime: missing, building"
  xcrun simctl runtime dyld_shared_cache update "$runtime"
  until compgen -G "/Library/Developer/CoreSimulator/Caches/dyld/*/$runtime.*" >/dev/null || ((waited >= 900)); do
    sleep 10
    waited=$((waited + 10))
  done
  echo "dyld shared cache for $runtime: ready after ${waited} s"
}
settled() { local udid; udid=$(sim_udid "$@") || return; xcrun simctl bootstatus "$udid" -b >/dev/null || return; echo "$udid"; }

case "${1:-}" in
  lint)
    "${SWIFTLINT:-swiftlint}" lint --strict --quiet
    find Apps Packages UITests -name "*.swift" -not -name Package.swift -not -path "*/.build/*" -print0 | xargs -0 xcrun swift-format lint --strict
    ;;
  ios)
    UDID=$(settled "$IPHONE")
    xcodebuild test "${COMMON[@]}" -scheme ViewerIOS -destination "platform=iOS Simulator,id=$UDID" "${UNSIGNED[@]}"
    # Build the release App Clip for device arm64 and enforce the <= 15 MB payload limit (E22-D8).
    xcodebuild build -workspace AlUmmahNow.xcworkspace -derivedDataPath "$DERIVED" -configuration Release \
      -scheme ViewerClip -destination "generic/platform=iOS" \
      -skipPackagePluginValidation -skipMacroValidation "${UNSIGNED[@]}"
    CLIP_APP="$DERIVED/Build/Products/Release-iphoneos/ViewerClip.app"
    CLIP_BYTES=$(python3 -c 'import os,sys; p=sys.argv[1]; print(sum(os.path.getsize(os.path.join(r,f)) for r,_,fs in os.walk(p) for f in fs if not os.path.islink(os.path.join(r,f))))' "$CLIP_APP")
    MAX_CLIP_BYTES=$((15 * 1024 * 1024))
    echo "ViewerClip.app Release-iphoneos payload: ${CLIP_BYTES} bytes (cap: ${MAX_CLIP_BYTES} bytes)"
    if (( CLIP_BYTES > MAX_CLIP_BYTES )); then
      echo "error: ViewerClip.app (${CLIP_BYTES} bytes) exceeds 15 MB App Clip cap (${MAX_CLIP_BYTES} bytes)" >&2
      exit 1
    fi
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
    xcodebuild test "${COMMON[@]}" -scheme ViewerIOS -only-testing:ViewerIOSUITests \
      -destination "platform=iOS Simulator,id=$UDID" "${UNSIGNED[@]}"
    ;;
  tvos)
    UDID=$(settled "Apple TV 4K (3rd generation)" tvOS "$TVOS_OS")
    xcodebuild test "${COMMON[@]}" -scheme ViewerTV -parallel-testing-enabled NO \
      -destination "platform=tvOS Simulator,id=$UDID" "${UNSIGNED[@]}"
    ;;
  mac)
    xcodebuild test "${COMMON[@]}" -scheme ViewerMac -destination "platform=macOS" "${ADHOC[@]}"
    ;;
  studio)
    UDID=$(settled "$IPHONE")
    xcodebuild test "${COMMON[@]}" -scheme StudioIOS -parallel-testing-enabled NO -destination "platform=iOS Simulator,id=$UDID" "${UNSIGNED[@]}"
    # Shut down the iOS simulator before Mac UI tests so simulator daemons (e.g. MobileCal) cannot crash and pop a
    # system alert over the Mac window.
    xcrun simctl shutdown "$UDID" 2>/dev/null || true
    if [[ -n "${CI:-}" ]]; then killall UserNotificationCenter 2>/dev/null || true; fi
    # A UI test that hangs fails after its allowance (with a hang report) instead of using up the job.
    xcodebuild test "${COMMON[@]}" -scheme StudioMac -destination "platform=macOS" \
      -test-timeouts-enabled YES -default-test-execution-time-allowance 600 -maximum-test-execution-time-allowance 900 \
      "${ADHOC[@]}"
    ;;
  boot)
    # CI runs this first, so the simulator settles while the job installs tools and builds.
    case "${2:-}" in
      ios | studio | admin | live-qa) boot_early "$IPHONE" ;;
      ipad | admin-ipad) boot_early "$IPAD" ;;
      *) echo "boot: nothing to boot early for ${2:-}" ;;
    esac
    ;;
  admin)
    # The Admin app on fixtures (no network, no pushes, no AI): unit tests and UI flows on iPhone. iPad: admin-ipad.
    UDID=$(settled "$IPHONE")
    xcodebuild test "${COMMON[@]}" -scheme AdminIOS -destination "platform=iOS Simulator,id=$UDID" "${UNSIGNED[@]}"
    ;;
  admin-ipad)
    UDID=$(settled "$IPAD")
    xcodebuild test "${COMMON[@]}" -scheme AdminIOS -only-testing:AdminIOSUITests \
      -destination "platform=iOS Simulator,id=$UDID" "${UNSIGNED[@]}"
    ;;
  admin-mac)
    xcodebuild test "${COMMON[@]}" -scheme AdminMac -destination "platform=macOS" "${ADHOC[@]}"
    ;;
  live-qa)
    # Real sign-in, upload and manage against auth.qa and videos.api.qa, as the QA creator, then the viewer's sign-in. Signed to run locally
    # (ad hoc), because the Keychain needs entitlements. Keep the same simulator and session through sign-in,
    # upload, and manage. The last test cleans up the uploads and signs out.
    : "${AUN_QA_EMAIL:?}" "${AUN_QA_PASSWORD:?}"
    export TEST_RUNNER_AUN_LIVE_QA=1 TEST_RUNNER_AUN_QA_EMAIL="$AUN_QA_EMAIL"
    export TEST_RUNNER_AUN_QA_PASSWORD="$AUN_QA_PASSWORD"
    UDID=$(settled "$IPHONE")
    # Xcode may rotate its default bundles. Keep one explicit private result per stage for the report.
    RESULTS="${AUN_LIVE_QA_RESULTS:-$DERIVED/LiveQAResults/$(uuidgen)}"
    mkdir -p "$RESULTS"
    # Allow for the upload (240 s) and content indexing (180 s), but bound every XCTest.
    for tests in LiveQASignInTests LiveQAUploadTests LiveQAManageTests; do
      echo "Live QA stage: $tests"
      TEST_RUNNER_AUN_EXPECT_TEST_UPLOADS=1 xcodebuild test "${COMMON[@]}" -scheme StudioIOS \
        "-only-testing:StudioIOSUITests/$tests" \
        -destination "platform=iOS Simulator,id=$UDID" \
        -parallel-testing-enabled NO -collect-test-diagnostics never \
        -test-timeouts-enabled YES -default-test-execution-time-allowance 420 -maximum-test-execution-time-allowance 420 \
        -resultBundlePath "$RESULTS/$tests.xcresult" "${ADHOC[@]}"
    done
    # The viewer app: the same QA account signs in through the Viewer client, then signs out.
    echo "Live QA stage: LiveQAViewerSignInTests"
    xcodebuild test "${COMMON[@]}" -scheme ViewerIOS "-only-testing:ViewerIOSUITests/LiveQAViewerSignInTests" \
      -destination "platform=iOS Simulator,id=$UDID" \
      -parallel-testing-enabled NO -collect-test-diagnostics never \
      -test-timeouts-enabled YES -default-test-execution-time-allowance 420 -maximum-test-execution-time-allowance 420 \
      -resultBundlePath "$RESULTS/LiveQAViewerSignInTests.xcresult" "${ADHOC[@]}"
    ;;
  frames)
    # Review frames from one StudioIOS UI test class (its frames test runs only with AUN_FRAME_THEMES), on the CI iPad
    # and then the CI iPhone, one simulator at a time: build/frames/ipad.xcresult and build/frames/iphone.xcresult.
    CLASS="${2:-}"
    [[ "$CLASS" =~ ^[A-Za-z0-9_]+$ ]] || { echo "frames: give a StudioIOS UI test class name" >&2; exit 2; }
    mkdir -p build/frames
    for device in ipad iphone; do
      if [[ "$device" == ipad ]]; then UDID=$(settled "$IPAD"); else UDID=$(settled "$IPHONE"); fi
      rm -rf "build/frames/$device.xcresult"
      TEST_RUNNER_AUN_FRAME_THEMES=dark,light xcodebuild test "${COMMON[@]}" -scheme StudioIOS \
        -parallel-testing-enabled NO -destination "platform=iOS Simulator,id=$UDID" "${UNSIGNED[@]}" \
        "-only-testing:StudioIOSUITests/$CLASS" -resultBundlePath "build/frames/$device.xcresult"
      xcrun simctl shutdown "$UDID" 2>/dev/null || true
    done
    ;;
  *) echo "usage: $0 lint|ios|ipad|tvos|mac|studio|admin|admin-ipad|admin-mac|diagnostics-record|frames <test class>|live-qa|boot <job>" >&2; exit 2 ;;
esac
