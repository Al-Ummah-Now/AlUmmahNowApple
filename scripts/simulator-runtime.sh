# Shared simulator setup for CI and store screenshots. Call at the repository root.
resolve_tv() {
  local selection
  selection=$(python3 scripts/resolve_tvos.py) || return
  read -r tv_version tv_udid <<< "$selection"
  echo "Selected tvOS $tv_version, device $tv_udid" >&2
}
bounded() { perl -e 'alarm shift @ARGV; exec @ARGV' "$@"; } # seconds command...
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
    bounded 120 xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  done
  return 1
}
