"""Select an installed Apple TV before a test or screenshot pass starts."""

from collections import Counter
import json
import os
import subprocess


def choose(runtimes, devices, images, version, name):
    # simctl list runtimes may collapse two disk-image registrations into one profile.
    registrations = Counter(image.get("runtimeIdentifier") for image in images.values())
    ready = {image.get("runtimeIdentifier") for image in images.values() if image.get("state") == "Ready"}
    profiles = Counter(runtime["identifier"] for runtime in runtimes)
    available = [
        r for r in runtimes
        if r["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.tvOS-")
        and r.get("isAvailable") and r["identifier"] in ready
        and profiles[r["identifier"]] == registrations[r["identifier"]] == 1
    ]

    def priority(runtime):
        parts = tuple(map(int, runtime["version"].split(".")))
        return runtime["version"] == version, parts

    def device_priority(device):
        model = device["name"]
        return model != name, "4K" not in model or "(at 1080p)" in model, model, device["udid"]

    for runtime in sorted(available, key=priority, reverse=True):
        tvs = [
            d for d in devices.get(runtime["identifier"], [])
            if d.get("isAvailable") and d.get("deviceTypeIdentifier", "").startswith("com.apple.CoreSimulator.SimDeviceType.Apple-TV")
        ]
        if tvs:
            device = min(tvs, key=device_priority)
            return runtime["version"], device["udid"]
    raise SystemExit("No available Apple TV on a uniquely registered tvOS runtime")


if __name__ == "__main__":
    def simctl(*args):
        return json.loads(subprocess.check_output(["xcrun", "simctl", *args]))

    print(*choose(simctl("list", "-j", "runtimes")["runtimes"], simctl("list", "-j", "devices", "available")["devices"],
                  simctl("runtime", "list", "-j"), os.getenv("AUN_TVOS_SIM_OS", "27.2"),
                  os.getenv("AUN_TVOS_SIM_DEVICE", "Apple TV 4K (4th generation)")))
