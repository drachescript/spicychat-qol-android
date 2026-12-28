import unittest
import hashlib
import json
from unittest.mock import patch

from development_release import floor, reserve, stable_guard, parse_signer, stable_metadata, URL, PACKAGE


class PreviewReservationTests(unittest.TestCase):
    def test_pair(self):
        self.assertEqual(reserve("android-preview-v0.2.0-dev.1-162-163"),
                         ("0.2.0-dev.1", 1, 162, 163))

    def test_same_code_pair(self):
        tag = "android-preview-v0.2.0-dev.1-162-162"
        self.assertEqual(reserve(tag), ("0.2.0-dev.1", 1, 162, 162))
        self.assertEqual(floor([tag]), 162)
        with self.assertRaises(ValueError):
            floor([tag, "android-preview-v0.2.0-dev.2-162-163"])

    def test_invalid(self):
        for tag in ("android-preview-v0.2.0-dev.0-162-163",
                    "android-preview-v0.2.0-dev.1-163-162",
                    "android-preview-v0.2.0-dev.1-162-164",
                    "android-preview-v0.2.0-dev.1-2100000000-2100000001",
                    "android-preview-v0.2.0-dev.1-0162-163",
                    "v0.2.0-dev.1"):
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                reserve(tag)

    def test_reserved_floor(self):
        a = "android-preview-v0.2.0-dev.1-162-163"
        b = "android-preview-v0.2.0-dev.2-164-165"
        self.assertEqual(floor([]), 0)
        self.assertEqual(floor([a,b]), 165)
        self.assertEqual(floor([a,b], exclude=b), 163)
        with self.assertRaises(ValueError):
            floor([a, "android-preview-v0.2.0-dev.3-163-164"])
        with self.assertRaises(ValueError):
            floor(["android-preview-invalid"])
        with patch("development_release.remote_refs", return_value={"refs/tags/"+a:"a"*40}), \
             patch("development_release.api", return_value={}), \
             patch("development_release.stable_metadata", return_value={"versionCode": 161}):
            for code in (162, 163):
                with self.assertRaises(ValueError):
                    stable_guard(code)
            stable_guard(164)


    def test_published_code_floor(self):
        with patch("development_release.remote_refs", return_value={}), \
             patch("development_release.api", return_value={}), \
             patch("development_release.stable_metadata", return_value={"versionCode": 169}):
            with self.assertRaises(ValueError):
                stable_guard(169)
            stable_guard(170)


class SignerTests(unittest.TestCase):
    def test_supported_formats(self):
        for label in ("certificate", "certificate #1"):
            self.assertEqual(parse_signer(
                f"Number of signers: 1\nSigner #1 {label} SHA-256 digest: {'A'*64}\n"),
                "a"*64)

    def test_reject_ambiguous_signers(self):
        line = f"Signer #1 certificate SHA-256 digest: {'a'*64}\n"
        for report in ("", line, "Number of signers: 2\n"+line,
                       "Number of signers: 1\n"+line+line,
                       "Number of signers: 1\n"+line.replace("#1", "#2")):
            with self.subTest(report=report), self.assertRaises(ValueError):
                parse_signer(report)


    def test_actual_v2_report(self):
        report = """Verifies
Verified using v2 scheme (APK Signature Scheme v2): true
Number of signers: 1
V2 Signer: certificate DN: C=US, O=Android, CN=Android Debug
V2 Signer: certificate SHA-256 digest: 9c7f13963a0adb30acbe6916221c925bcdc686dd2d11e1dd317c8e57e7628795
V2 Signer: public key SHA-256 digest: f936648311bb694632a7ce01b16a3e1309fefee91be63c19f16573e0f27fe337
"""
        self.assertEqual(parse_signer(report),
                         "9c7f13963a0adb30acbe6916221c925bcdc686dd2d11e1dd317c8e57e7628795")
        with self.assertRaises(ValueError):
            parse_signer(report.replace("Number of signers: 1", "Number of signers: 2"))
        with self.assertRaises(ValueError):
            parse_signer(report + report.splitlines()[4] + "\n")

class StableMetadataTests(unittest.TestCase):
    def test_immutable_hotfix_does_not_require_canonical_asset_replacement(self):
        tag = "v0.1.90"
        digest = "a" * 64
        name = f"SpicyChat-QOL-Android-{tag}-build-169-{digest[:16]}.apk"
        def asset(filename, size, sha, ident):
            return {"name": filename, "size": size, "digest": "sha256:" + sha,
                    "id": ident, "browser_download_url": f"{URL}/releases/download/{tag}/{filename}"}
        apk = asset(name, 100, digest, 2)
        data = {"versionCode": 169, "versionName": tag[1:], "tag": tag,
                "packageName": PACKAGE, "apkFile": name,
                "apkUrl": apk["browser_download_url"], "sha256": digest}
        raw = json.dumps(data).encode()
        release = {"tag_name": tag, "draft": False, "prerelease": False, "id": 1,
                   "assets": [asset("update.json", len(raw), hashlib.sha256(raw).hexdigest(), 3),
                              asset(f"SpicyChat-QOL-Android-{tag}.apk", 100, "b"*64, 1), apk]}
        with patch("development_release.get", return_value=raw):
            self.assertEqual(stable_metadata(release)["assetId"], 2)
            apk["digest"] = "sha256:" + "c"*64
            with self.assertRaises(ValueError):
                stable_metadata(release)
