"""Offline credential-cache boundary checks; never reads real credentials."""

import json
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lab"))
import client


class TokenCache(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.cache = Path(self.directory.name) / "credentials/token.json"
        self.setting = patch.object(client, "TOKEN_CACHE", self.cache)
        self.setting.start()
        self.addCleanup(self.setting.stop)
        self.inventory = {
            "lab_id": "test-only",
            "base_url": "http://lab.invalid:8124",
            "credential_item_id": "lab-item",
        }

    def test_first_read_is_private_and_following_process_reuses_it_without_a_credential_read(
        self,
    ):
        with patch.object(
            client, "read_secret", return_value={"value": "fixture-token"}
        ) as op:
            self.assertEqual(client.api_token(self.inventory), "fixture-token")
        self.assertEqual(op.call_count, 1)
        self.assertEqual(op.call_args.kwargs["field"], "Lab API Token")
        self.assertEqual(stat.S_IMODE(self.cache.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(self.cache.parent.stat().st_mode), 0o700)
        with patch.object(
            client, "read_secret", side_effect=AssertionError("unexpected read")
        ):
            self.assertEqual(client.api_token(self.inventory), "fixture-token")

    def test_different_lab_or_origin_cannot_reuse_old_credential(self):
        client._cache_token(client._token_identity(self.inventory), "old-fixture")
        for field in ("lab_id", "base_url", "credential_item_id"):
            other = {**self.inventory, field: "another-value"}
            with patch.object(
                client, "read_secret", side_effect=RuntimeError("access required")
            ) as op:
                with self.assertRaises(RuntimeError):
                    client.api_token(other)
                op.assert_called_once()
        self.assertEqual(client.api_token(self.inventory), "old-fixture")

    def test_failed_refresh_or_failed_atomic_replace_preserves_working_cache(self):
        client._cache_token(client._token_identity(self.inventory), "working-fixture")
        with patch.object(
            client, "read_secret", side_effect=RuntimeError("access denied")
        ):
            with self.assertRaises(RuntimeError):
                client.api_token(self.inventory, refresh=True)
        with patch.object(
            client, "read_secret", return_value={"value": "replacement"}
        ), patch.object(client.os, "replace", side_effect=OSError("write failed")):
            with self.assertRaises(OSError):
                client.api_token(self.inventory, refresh=True)
        self.assertEqual(client.api_token(self.inventory), "working-fixture")
        self.assertEqual(list(self.cache.parent.glob(".token-*")), [])

    def test_explicit_refresh_replaces_token_and_cache_contents_are_minimal(self):
        client._cache_token(client._token_identity(self.inventory), "old-fixture")
        with patch.object(
            client, "read_secret", return_value=[{"value": "new-fixture"}]
        ):
            self.assertEqual(
                client.api_token(self.inventory, refresh=True), "new-fixture"
            )
        contents = json.loads(self.cache.read_text())
        self.assertEqual(set(contents), {"identity", "token"})
        self.assertEqual(contents["identity"], self.inventory)

    def test_symlink_cache_is_refused_without_a_credential_read_or_overwriting_target(
        self,
    ):
        self.cache.parent.mkdir()
        outside = self.cache.parent / "outside"
        outside.write_text("must stay unchanged")
        self.cache.symlink_to(outside)
        with patch.object(
            client, "read_secret", side_effect=AssertionError("unexpected read")
        ):
            with self.assertRaises(OSError):
                client.api_token(self.inventory)
        self.assertEqual(outside.read_text(), "must stay unchanged")

    def test_cache_directory_ignores_itself(self):
        client._cache_token("test-only", "token")
        self.assertEqual((self.cache.parent.parent / ".gitignore").read_text(), "*\n")


class ReadSecret(unittest.TestCase):
    inventory = {
        "credential_commands": {
            "field": ["secret-tool", "show", "{item}", "--field", "{field}"],
        }
    }

    def test_fills_the_private_command_template(self):
        result = subprocess.CompletedProcess(
            [], 0, stdout='{"value": "fixture"}', stderr=""
        )
        with patch.object(client.subprocess, "run", return_value=result) as run:
            value = client.read_secret(
                self.inventory, "field", item="lab-item", field="Lab API Token"
            )
        self.assertEqual(value, {"value": "fixture"})
        self.assertEqual(
            run.call_args.args[0],
            ["secret-tool", "show", "lab-item", "--field", "Lab API Token"],
        )

    def test_an_unconfigured_command_is_refused_before_running_anything(self):
        with patch.object(client.subprocess, "run") as run:
            with self.assertRaises(ValueError):
                client.read_secret({}, "field", item="lab-item", field="Lab API Token")
        run.assert_not_called()

    def test_a_failed_lookup_reports_no_output(self):
        failed = subprocess.CompletedProcess(
            [], 1, stdout="fixture-secret", stderr="fixture-secret"
        )
        with patch.object(client.subprocess, "run", return_value=failed):
            with self.assertRaises(RuntimeError) as raised:
                client.read_secret(
                    self.inventory, "field", item="lab-item", field="Lab API Token"
                )
        self.assertNotIn("fixture-secret", str(raised.exception))


if __name__ == "__main__":
    unittest.main()
