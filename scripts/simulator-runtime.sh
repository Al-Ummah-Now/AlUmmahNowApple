# Shared simulator setup for CI and store screenshots. Call at the repository root.
resolve_tv() {
  local selection
  selection=$(python3 scripts/resolve_tvos.py) || return
  read -r tv_version tv_udid <<< "$selection"
  echo "Selected tvOS $tv_version, device $tv_udid" >&2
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
