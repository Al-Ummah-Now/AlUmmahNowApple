# Shared simulator setup for CI and store screenshots. Call at the repository root.
resolve_tv() {
  local selection
  selection=$(python3 scripts/resolve_tvos.py) || return
  read -r tv_version tv_udid <<< "$selection"
  echo "Selected tvOS $tv_version, device $tv_udid" >&2
}
bounded() { perl -e 'alarm shift @ARGV; exec @ARGV' "$@"; } # seconds command...
# The busiest processes by name: simulator processes have paths longer than a line.
busiest() { # count
  ps -Ao pid=,pcpu=,pmem=,etime=,comm= -r | sed -E 's#/.*/##' | sed -n "1,$1p"
}
# What a simulator that hangs was doing: its screen, what the app's threads wait for and how busy the computer is. Two
# jobs in a row took twice their time on a query that timed out, passed on the second try and left nothing to look at
# (2026-12-29, run 52475112998). Only where AUN_SIM_EVIDENCE names a folder: CI uploads that folder for anyone to read,
# so never set it where a real account signs in (live QA). Never fails. The screen comes first, and nothing here is
# heavy: a computer this busy is two minutes late with anything else, and the tests still run.
sim_evidence() { # udid reason
  [[ -n "${AUN_SIM_EVIDENCE:-}" ]] || return 0
  local udid=$1 reason=$2 dir pid screen_pid
  dir="$AUN_SIM_EVIDENCE/$(date -u +%H%M%S)-$(LC_ALL=C tr -cs 'A-Za-z0-9' '-' <<<"$reason" | cut -c1-50 | sed 's/-*$//')"
  mkdir -p "$dir" || return 0
  date +%s >"$dir/started"
  { bounded 60 xcrun simctl io "$udid" screenshot "$dir/screen.png" >/dev/null 2>&1 && date -u +'%T UTC: taken' \
    || echo "The simulator gave no screenshot in 60 s"; } >"$dir/screenshot.txt" 2>&1 &
  screen_pid=$!
  {
    echo "$(date -u +'%F %T') UTC: $reason"
    echo "Load $(sysctl -n vm.loadavg), $(sysctl -n hw.ncpu) CPUs"
    busiest 30
    vm_stat
  } >"$dir/computer.txt" 2>&1 || true
  # The app itself, by its place on this simulator: not its widgets and not the test runner.
  pid=$(ps -Awwo pid=,comm= | grep "/Devices/$udid/data/Containers/Bundle/Application/" | grep -vE '\.appex/|-Runner$' \
    | awk 'NR == 1 {print $1}' || true)
  if [[ -z "$pid" ]]; then
    echo "The app was not running" >"$dir/app-threads.txt"
  elif ! bounded 90 sample "$pid" 1 10 -file "$dir/app-threads.txt" >/dev/null 2>&1; then
    echo "No answer about the app's threads in 90 s" >>"$dir/app-threads.txt"
  fi
  wait "$screen_pid" || true
  echo "::warning title=Slow simulator::$reason. Saved in the simulator evidence: ${dir##*/}" >&2
}
# The simulator's log around each of those moments. Reading it is heavy (hundreds of thousands of lines), so only once
# the tests are over, or before the simulator is shut down.
sim_evidence_logs() { # udid
  [[ -n "${AUN_SIM_EVIDENCE:-}" ]] || return 0
  local started dir at
  for started in "$AUN_SIM_EVIDENCE"/*/started; do
    [[ -f "$started" ]] || continue
    dir=${started%/started}
    at=$(<"$started")
    rm -f "$started"
    { bounded 120 xcrun simctl spawn "$1" log show --style compact --start "@$((at - 120))" --end "@$((at + 60))" 2>&1 \
      || echo "The simulator's log ended early or gave no answer in 120 s"; } | gzip >"$dir/simulator.log.gz" || true
    tail -n 2000 "$HOME/Library/Logs/CoreSimulator/CoreSimulator.log" >"$dir/CoreSimulator.log" 2>/dev/null || true
  done
}
# Without the runtime's dyld shared cache every simulator process loads its frameworks one by one, which made app
# launches several times slower. Build it when the runner image lacks it (a no-op when it exists) and log which.
# iOS and tvOS runtimes share version numbers (27.0), so the runtime is chosen by platform as well.
dyld_cache() { # platform version
  local runtime waited=0
  runtime=$(xcrun simctl list -j runtimes | python3 -c '
import json, sys
platform, version = sys.argv[1:]
# Some iOS versions also have a device-specific runtime (for example the iPhone Duo).
version_suffix = version.replace(".", "-")
generic = f"com.apple.CoreSimulator.SimRuntime.{platform}-{version_suffix}"
runtime = next((r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r.get("isAvailable")
                and r["identifier"] == generic
                and r.get("version") == version), None)
if runtime is None: sys.exit(f"No available {platform} {version} runtime")
print(runtime)' "$1" "$2") || return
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
# What an iPhone or iPad simulator starts by itself and no fixture test uses. On a CI Mac (3 processors, 7 GB) it kept the load
# at 200 to 360 for 18 minutes after the boot without a single test, near 400 for half an hour with tests, and UI queries
# timed out (2026-12-30). The push service alone tried Apple's server six times a second for ever; with the two log services it
# kept busy it used a third of all the processor time. Without these jobs the tests ran at a load of about 10.
UNUSED_JOBS=(apsd chronod amsengagementd siriactionsd healthappd healthd homed newsd assistantd assistant_service
  intelligenceplatformd intelligenceflowd replicatord nanotimekitcompaniond fitcore financed ScreenTimeAgent remindd
  mediaanalysisd photoanalysisd suggestd tipsd weatherd icloudmailagent SafariBookmarksSyncAgent)
# Switches them off, also for later boots, once the simulator has booted: `simctl boot --disabledJob` changes nothing on
# iOS 27.2. Not for live QA, which signs in as a person does. A job that stays is named, and costs time only.
quiet() { # udid
  local job began=$SECONDS running left=()
  if [[ -n "${CI:-}" ]]; then sudo mdutil -a -i off >/dev/null 2>&1 || echo "warning: Spotlight still indexes this Mac"; fi
  bounded 600 xcrun simctl bootstatus "$1" -b >/dev/null || { echo "warning: $1 has not booted, nothing switched off"; return 0; }
  for job in "${UNUSED_JOBS[@]}"; do
    bounded 60 xcrun simctl spawn "$1" launchctl disable "user/foreground/com.apple.$job" >/dev/null 2>&1 || true
    bounded 60 xcrun simctl spawn "$1" launchctl bootout "user/foreground/com.apple.$job" >/dev/null 2>&1 || true
  done
  running=$(bounded 60 xcrun simctl spawn "$1" launchctl list 2>/dev/null || true)
  for job in "${UNUSED_JOBS[@]}"; do
    if grep -qE "[[:space:]]com\.apple\.$job\$" <<<"$running"; then left+=("$job"); fi
  done
  echo "Switched off ${#UNUSED_JOBS[@]} unused simulator jobs in $((SECONDS - began)) s; still there: ${left[*]:-none}"
}
# Waits until the Mac has done most of the work of a boot, at most CALM_LIMIT seconds, and says how long that took.
CALM_LOAD="${AUN_CALM_LOAD:-15}"
CALM_LIMIT="${AUN_CALM_LIMIT:-600}"
calm() {
  local first now began=$SECONDS
  first=$(load_now)
  now=$first
  while ((now >= CALM_LOAD && SECONDS - began < CALM_LIMIT)); do
    sleep "${AUN_CALM_POLL:-10}"
    now=$(load_now)
  done
  echo "Load $first before the tests, $now after waiting $((SECONDS - began)) s (until under $CALM_LOAD, at most $CALM_LIMIT s)"
}
load_now() { sysctl -n vm.loadavg | awk '{print int($2)}'; }
# Whether a simulator still answers: it can show its screen within a minute.
answers() { # udid
  local picture status=0
  picture=$(mktemp -d -t aun-answers)
  bounded 60 xcrun simctl io "$1" screenshot "$picture/screen.png" >/dev/null 2>&1 || status=1
  [[ -s "$picture/screen.png" ]] || status=1
  rm -rf "$picture"
  return "$status"
}
# Resolve an available simulator by device name, platform and runtime version.
sim_udid() {
  python3 - "$1" "${2:-iOS}" "${3:-$IOS_OS}" <<'PY'
import json, subprocess, sys
name, platform, version = sys.argv[1:]
# simctl can wait for ever on a CoreSimulator that stopped answering
runtimes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j", "runtimes"], timeout=180))["runtimes"]
ids = [r["identifier"] for r in runtimes if r["identifier"].startswith(f"com.apple.CoreSimulator.SimRuntime.{platform}-") and r.get("version") == version and r.get("isAvailable", True)]
devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j", "devices", "available"], timeout=180))["devices"]
for rid in ids:
    for d in devices.get(rid, []):
        if d["name"] == name:
            print(d["udid"]); sys.exit(0)
sys.exit(f"no {name} simulator on {platform} {version}")
PY
}
# CoreSimulator can lose a runtime for a while between steps (a tvOS device booted early was "no Apple TV 4K (3rd
# generation) simulator on tvOS 27.0" two minutes later), so the device is looked up again for up to three minutes.
found() { # name [platform version]
  local udid waited=0
  until udid=$(sim_udid "$@" 2>/dev/null); do
    ((waited >= 180)) && { sim_udid "$@"; return 1; }
    echo "waiting for the $1 simulator (${waited} s)" >&2
    sleep 15
    waited=$((waited + 15))
  done
  echo "$udid"
}
# simctl can wait for ever on a simulator that never finishes booting: a job sat 98 silent minutes here before its first
# test (2026-12-23, run 51415317768). Each wait has a limit, and the second attempt starts from a fresh boot.
settled() {
  local udid attempt
  for attempt in 1 2; do
    udid=$(found "$@") || return
    if bounded 600 xcrun simctl bootstatus "$udid" -b >/dev/null \
      && bounded 120 xcrun simctl list devices booted | grep -q "$udid"; then
      echo "$udid"
      return
    fi
    echo "Simulator $udid did not boot, or did not stay booted (attempt $attempt)." >&2
    sim_evidence "$udid" "$1 did not boot, attempt $attempt" >&2
    sim_evidence_logs "$udid" >&2
    bounded 120 xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  done
  return 1
}
