import base64
import os
import subprocess
import tempfile
import unittest

from asc_app_records import RECORDS, der_to_raw, development_count, missing_records, token


def b64decode(part):
    return base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))


def raw_to_der(raw):
    def integer(value):
        value = value.lstrip(b"\x00") or b"\x00"
        if value[0] & 0x80:
            value = b"\x00" + value
        return b"\x02" + bytes([len(value)]) + value
    body = integer(raw[:32]) + integer(raw[32:])
    return b"\x30" + bytes([len(body)]) + body


class CertificateTests(unittest.TestCase):
    def test_counts_only_development_certificates(self):
        certs = [{"attributes": {"certificateType": t}} for t in
                 ("DEVELOPMENT", "IOS_DEVELOPMENT", "MAC_APP_DEVELOPMENT", "DISTRIBUTION", "DEVELOPER_ID_APPLICATION")]
        self.assertEqual(development_count(certs), 3)


class TokenTests(unittest.TestCase):
    def test_es256_token_verifies_with_the_public_key(self):
        with tempfile.TemporaryDirectory() as tmp:
            key, pub, sig = (os.path.join(tmp, n) for n in ("key.p8", "pub.pem", "sig.der"))
            ec = subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout"],
                                capture_output=True, check=True).stdout
            p8 = subprocess.run(["openssl", "pkcs8", "-topk8", "-nocrypt"], input=ec,
                                capture_output=True, check=True).stdout.decode()
            with open(key, "w") as f:
                f.write(p8)
            subprocess.run(["openssl", "ec", "-in", key, "-pubout", "-out", pub], capture_output=True, check=True)
            jwt = token("KEY123", "issuer-uuid", p8, now=1000)
            header, claims, signature = jwt.split(".")
            self.assertIn(b'"kid": "KEY123"', b64decode(header))
            self.assertIn(b'"exp": 1600', b64decode(claims))
            raw = b64decode(signature)
            self.assertEqual(len(raw), 64)
            with open(sig, "wb") as f:
                f.write(raw_to_der(raw))
            verified = subprocess.run(["openssl", "dgst", "-sha256", "-verify", pub, "-signature", sig],
                                      input=f"{header}.{claims}".encode(), capture_output=True)
            self.assertEqual(verified.returncode, 0, verified.stdout + verified.stderr)

    def test_der_with_padded_integers(self):
        r, s = b"\x80" + b"\x01" * 31, b"\x00" * 31 + b"\x05"
        self.assertEqual(der_to_raw(raw_to_der(r + s)), r + s)


class RecordTests(unittest.TestCase):
    def test_missing_records_lists_name_platform_bundle(self):
        existing = {"net.alummahnow.viewer", "net.alummahnow.studio", "net.alummahnow.viewer.tv"}
        missing = missing_records(existing)
        self.assertIn(("Al Ummah Now for Mac", "macOS", "net.alummahnow.viewer.mac"), missing)
        self.assertIn(("Al Ummah Now Studio for Mac QA", "macOS", "net.alummahnow.studio.mac.qa"), missing)
        self.assertNotIn("net.alummahnow.viewer", [b for _, _, b in missing])
        self.assertEqual(len({b for _, _, b in RECORDS}), len(RECORDS))


if __name__ == "__main__":
    unittest.main()
