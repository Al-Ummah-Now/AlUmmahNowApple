import unittest

from resolve_tvos import choose


class TVDestinationTests(unittest.TestCase):
    def test_preference_and_fallback_use_only_unique_available_apple_tv_runtimes(self):
        runtimes, devices, images = [], {}, {}
        for version in ["27.0", "27.2", "27.10", "28.0"]:
            rid = "com.apple.CoreSimulator.SimRuntime.tvOS-" + version.replace(".", "-")
            runtimes.append({"identifier": rid, "version": version, "isAvailable": version != "28.0"})
            images[version] = {"runtimeIdentifier": rid, "state": "Ready"}
            devices[rid] = [{"deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K",
                             "name": "Apple TV", "udid": version, "isAvailable": True}]
        preferred = runtimes[1]["identifier"]
        devices[preferred].append(dict(devices[preferred][0], name="Preferred TV", udid="chosen"))
        def select():
            return choose(runtimes, devices, images, "27.2", "Preferred TV")
        self.assertEqual(select(), ("27.2", "chosen"))
        fallback = devices[runtimes[2]["identifier"]]
        fallback.extend([
            dict(fallback[0], name="Apple TV 4K (2nd generation) (at 1080p)", udid="1080p"),
            dict(fallback[0], name="Apple TV 4K (3rd generation)", udid="4k"),
        ])
        images["duplicate"] = images["27.2"]
        self.assertEqual(select(), ("27.10", "4k"))
        fallback[-1]["isAvailable"] = False
        self.assertEqual(select(), ("27.10", "27.10"))
        for device in fallback:
            device["isAvailable"] = False
        self.assertEqual(select(), ("27.0", "27.0"))
