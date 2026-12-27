"""Runs settle_push from release-export.sh on a real, ad hoc signed Mac app, with Apple's part (the export) stood in for."""
import json
import os
import plistlib
import subprocess
import sys
import tempfile
import textwrap
import unittest

from adhoc_sign_archive import entitlement_keys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PUSH = "com.apple.developer.aps-environment"
SANDBOX = "com.apple.security.app-sandbox"

# -showBuildSettings answers for the app; -exportArchive does what APPLE says and never uploads.
XCODEBUILD = """\
#!/usr/bin/env bash
set -e
if [[ "$1" == -showBuildSettings ]]; then cat "$FAKE/settings.json"; exit; fi
echo export >> "$FAKE/calls"
while [[ $# -gt 0 ]]; do
  case "$1" in -archivePath) archive="$2" ;; -exportPath) out="$2" ;; esac
  shift
done
app="$archive/Products/Applications/ViewerMac.app"
if [[ "$APPLE" == refuses ]]; then echo "error: No profiles found with Push Notifications" >&2; exit 70; fi
mkdir -p "$out" && cp -R "$app" "$out/"
if [[ "$APPLE" == drops ]]; then /usr/bin/codesign --force --sign - --entitlements "$FAKE/sandbox.plist" "$out/ViewerMac.app"; fi
"""
# The ad hoc signature reads as Apple's distribution certificate.
CODESIGN = """\
#!/usr/bin/env bash
if [[ "$1" == -dvv ]]; then echo "Authority=Apple Distribution: Example" >&2; exit; fi
exec /usr/bin/codesign "$@"
"""


@unittest.skipUnless(sys.platform == "darwin", "codesign is on the Mac")
class SettlePushTests(unittest.TestCase):
    def settle(self, apple):
        """(exit code, output, the archived app's entitlements, exports asked for)."""
        with tempfile.TemporaryDirectory() as tmp:
            app = os.path.join(tmp, "V.xcarchive/Products/Applications/ViewerMac.app")
            os.makedirs(os.path.join(app, "Contents/MacOS"))
            subprocess.run(["cp", "/usr/bin/true", os.path.join(app, "Contents/MacOS/ViewerMac")], check=True)
            with open(os.path.join(app, "Contents/Info.plist"), "wb") as f:
                plistlib.dump({"CFBundleIdentifier": "example.viewer.mac", "CFBundleExecutable": "ViewerMac"}, f)
            with open(os.path.join(tmp, "sandbox.plist"), "wb") as f:
                plistlib.dump({SANDBOX: True}, f)
            with open(os.path.join(tmp, "settings.json"), "w") as f:
                json.dump([{"buildSettings": {
                    "FULL_PRODUCT_NAME": "ViewerMac.app", "SRCROOT": ROOT, "AUN_LINK_HOST": "videos.test",
                    "CODE_SIGN_ENTITLEMENTS": "Apps/ViewerMac/ViewerMac.entitlements"}}], f)
            os.mkdir(os.path.join(tmp, "bin"))
            for name, text in (("xcodebuild", XCODEBUILD), ("codesign", CODESIGN)):
                with open(os.path.join(tmp, "bin", name), "w") as f:
                    f.write(text)
                os.chmod(f.name, 0o755)
            script = textwrap.dedent("""\
                set -euo pipefail
                source scripts/release-export.sh
                python3 scripts/adhoc_sign_archive.py "$ARCHIVE" "${ARCHIVE_ARGS[@]}"
                settle_push
                echo went on to the upload
                """)
            env = {**os.environ, "PATH": f"{tmp}/bin:{os.environ['PATH']}", "FAKE": tmp, "APPLE": apple, "WORK": tmp,
                   "SCHEME": "ViewerMac", "CONFIG": "Release", "ARCHIVE": f"{tmp}/V.xcarchive"}
            run = subprocess.run(["bash", "-c", 'ARCHIVE_ARGS=(-scheme ViewerMac); AUTH=(-x)\n' + script], cwd=ROOT, env=env,
                                 capture_output=True, text=True)
            with open(os.path.join(tmp, "calls")) as f:
                calls = len(f.readlines())
            return run.returncode, run.stdout + run.stderr, entitlement_keys(app), calls

    def test_with_the_capability_the_app_keeps_push(self):
        code, output, keys, calls = self.settle("signs")
        self.assertEqual((code, calls), (0, 1), output)
        self.assertIn("went on to the upload", output)
        self.assertNotIn("ships without", output)
        self.assertIn(PUSH, keys)

    def test_without_it_the_release_goes_on_without_push(self):
        for apple in ("refuses", "drops"):
            code, output, keys, _ = self.settle(apple)
            self.assertEqual(code, 0, output)
            self.assertIn("went on to the upload", output)
            self.assertIn("::warning title=ViewerMac Release ships without notifications::", output)
            self.assertNotIn(PUSH, keys)
            self.assertIn(SANDBOX, keys)
            self.assertIn("com.apple.developer.associated-domains", keys)


if __name__ == "__main__":
    unittest.main()
