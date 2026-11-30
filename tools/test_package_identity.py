#!/usr/bin/env python3
"""The package checks read every package identity from the drivers' Lua modules."""

import shutil
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from package_identities import LUA, load  # noqa: E402


@unittest.skipUnless(shutil.which("luajit"), "luajit is not installed")
class PackageIdentityTest(unittest.TestCase):
    def test_every_package_has_a_model_proxies_and_kind(self):
        rows = load()
        kinds = {row["kind"] for row in rows.values()}
        self.assertEqual(kinds, {"suite", "endpoint", "variant", "companion"})
        for file, row in rows.items():
            self.assertTrue(file.endswith(".c4z"), file)
            self.assertIsInstance(row["model"], str, file)
            self.assertIsInstance(row["proxies"], dict, file)

    def test_fan_variants_share_the_fan_model_and_proxies(self):
        rows = load()
        fan = rows["HA.Fan.c4z"]
        variants = [row for row in rows.values() if row["kind"] == "variant"]
        self.assertTrue(variants)
        for row in variants:
            self.assertEqual(
                (row["model"], row["proxies"]), (fan["model"], fan["proxies"])
            )

    def test_two_packages_with_one_file_fail_by_name(self):
        duplicate = LUA.replace(
            "\nio.write(",
            '\nadd(ids.packages.light.file, "Copy", nil, "suite")\nio.write(',
        )
        with self.assertRaises(SystemExit) as raised:
            load(duplicate)
        self.assertIn("two packages share the file HA.Light.c4z", str(raised.exception))


if __name__ == "__main__":
    unittest.main()
