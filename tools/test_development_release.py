import unittest
from unittest.mock import patch

from development_release import floor, reserve, stable_guard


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
        with patch("development_release.remote_refs", return_value={"refs/tags/"+a:"a"*40}):
            for code in (162, 163):
                with self.assertRaises(ValueError):
                    stable_guard(code)
            stable_guard(164)
