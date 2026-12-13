"""Unit tests for _sync_oidc.py."""

import importlib.util
import subprocess
import tempfile
import unittest
from pathlib import Path

MODULE_PATH = Path(__file__).with_name("_sync_oidc.py")
SPEC = importlib.util.spec_from_file_location("forgejo_sync_oidc", MODULE_PATH)
assert SPEC and SPEC.loader
sync_mod = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(sync_mod)


SAMPLE_SPEC = {
    "name": "Zitadel",
    "provider": "openidConnect",
    "key": "client-123",
    "auto_discover_url": "https://issuer.example/.well-known/openid-configuration",
    "scopes": ["openid", "profile", "email"],
    "group_claim_name": "forgejo_roles",
    "admin_group": "admin",
    "skip_local_2fa": True,
}


class TestSyncOidc(unittest.TestCase):
    def test_parse_auth_id_handles_header_and_multiple_rows(self) -> None:
        output = (
            "ID\tName\tType\tEnabled\n"
            "1\tGitHub\tOAuth2\ttrue\n"
            "2\tZitadel\tOAuth2\ttrue\n"
        )
        self.assertEqual(sync_mod.parse_auth_id(output, "Zitadel"), "2")
        self.assertIsNone(sync_mod.parse_auth_id(output, "Missing"))

    def test_build_oauth_args_repeats_scopes_and_includes_optional_flags(self) -> None:
        add_args = sync_mod.build_oauth_args(SAMPLE_SPEC, "sec-1", None)
        self.assertEqual(add_args[:3], ["admin", "auth", "add-oauth"])
        self.assertIn("--skip-local-2fa", add_args)
        scope_pairs = [
            add_args[i : i + 2]
            for i in range(len(add_args) - 1)
            if add_args[i] == "--scopes"
        ]
        self.assertEqual(
            scope_pairs,
            [["--scopes", "openid"], ["--scopes", "profile"], ["--scopes", "email"]],
        )

        upd_args = sync_mod.build_oauth_args(SAMPLE_SPEC, "sec-1", "7")
        self.assertEqual(
            upd_args[:5],
            ["admin", "auth", "update-oauth", "--id", "7"],
        )

    def test_adds_missing_auth_source_even_if_stale_stamp_matches(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            stamp = tmp_dir / "oidc-sync.sha256"
            sync_mod.write_stamp_atomic(
                stamp,
                sync_mod.compute_digest(SAMPLE_SPEC, "sec-1"),
            )
            calls: list[list[str]] = []

            def fake_runner(cmd, **kwargs):
                calls.append(cmd)
                if "list" in cmd:
                    return subprocess.CompletedProcess(
                        cmd, 0, stdout="ID\tName\tType\tEnabled\n", stderr=""
                    )
                return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

            result = sync_mod.sync_oidc(
                forgejo_bin="/bin/forgejo",
                app_ini=tmp_dir / "app.ini",
                spec=SAMPLE_SPEC,
                secret="sec-1",
                stamp_path=stamp,
                runner=fake_runner,
            )
            self.assertEqual(result, "added")
            self.assertEqual(len(calls), 2)
            self.assertIn("add-oauth", calls[1])

    def test_skips_when_db_has_source_and_stamp_matches(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            stamp = tmp_dir / "oidc-sync.sha256"
            sync_mod.write_stamp_atomic(
                stamp,
                sync_mod.compute_digest(SAMPLE_SPEC, "sec-1"),
            )
            calls: list[list[str]] = []

            def fake_runner(cmd, **kwargs):
                calls.append(cmd)
                return subprocess.CompletedProcess(
                    cmd,
                    0,
                    stdout="ID\tName\tType\tEnabled\n4\tZitadel\tOAuth2\ttrue\n",
                    stderr="",
                )

            result = sync_mod.sync_oidc(
                forgejo_bin="/bin/forgejo",
                app_ini=tmp_dir / "app.ini",
                spec=SAMPLE_SPEC,
                secret="sec-1",
                stamp_path=stamp,
                runner=fake_runner,
            )
            self.assertEqual(result, "unchanged")
            self.assertEqual(len(calls), 1)

    def test_updates_when_secret_or_spec_changes_and_refreshes_stamp(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            stamp = tmp_dir / "oidc-sync.sha256"
            sync_mod.write_stamp_atomic(
                stamp,
                sync_mod.compute_digest(SAMPLE_SPEC, "old-secret"),
            )
            calls: list[list[str]] = []

            def fake_runner(cmd, **kwargs):
                calls.append(cmd)
                if "list" in cmd:
                    return subprocess.CompletedProcess(
                        cmd,
                        0,
                        stdout="ID\tName\tType\tEnabled\n9\tZitadel\tOAuth2\ttrue\n",
                        stderr="",
                    )
                return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

            result = sync_mod.sync_oidc(
                forgejo_bin="/bin/forgejo",
                app_ini=tmp_dir / "app.ini",
                spec=SAMPLE_SPEC,
                secret="new-secret",
                stamp_path=stamp,
                runner=fake_runner,
            )
            self.assertEqual(result, "updated")
            self.assertEqual(len(calls), 2)
            self.assertIn("update-oauth", calls[1])
            self.assertIn("9", calls[1])
            self.assertEqual(
                stamp.read_text(encoding="utf-8").strip(),
                sync_mod.compute_digest(SAMPLE_SPEC, "new-secret"),
            )


if __name__ == "__main__":
    unittest.main()
