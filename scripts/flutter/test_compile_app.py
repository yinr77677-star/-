"""Publisher-side offline regression tests. Never load a real configuration."""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import compile_app as app


class BuildTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name).absolute() / "input with spaces.json"
        self.env = {app.CONFIG: str(self.path)}
        self.fake = {"api_id": 1, "api_hash": "f" * 32}
        self.path.write_text(json.dumps(self.fake), encoding="utf-8-sig")

    def test_bom_and_default_location(self):
        self.assertEqual(app.publisher_keys(self.env), self.fake)
        home = self.path.parent
        path = home / ".config/messagebridge/Application.json"
        path.parent.mkdir(parents=True)
        self.path.rename(path)
        with patch.object(app.Path, "home", return_value=home):
            self.assertEqual(app.publisher_keys({}), self.fake)

    def test_missing_relative_repo_and_invalid_values_block_distribution(self):
        for path in (
            "relative.json",
            str(self.path.parent / "missing.json"),
            str(app.ROOT / "config/Application.example.json"),
        ):
            with self.assertRaises(SystemExit):
                app.publisher_keys({app.CONFIG: path})
        for changes in (
            {"api_id": True},
            {"api_id": "1"},
            {"api_id": 0},
            {"api_id": 2**31},
            {"api_hash": "g" * 32},
            {"api_hash": "f" * 31},
            {"api_hash": None},
            {"extra": "test"},
        ):
            self.path.write_text(json.dumps({**self.fake, **changes}), encoding="utf-8")
            with self.assertRaises(SystemExit) as caught:
                app.publisher_keys(self.env)
            self.assertNotIn(self.fake["api_hash"], str(caught.exception))

    def test_duplicate_fields_malformed_or_oversized(self):
        for raw in [
            b"bad json",
            b" " * 1025,
            json.dumps(self.fake).replace("{", '{"api_id": 1,').encode(),
        ]:
            self.path.write_bytes(raw)
            with self.assertRaises(SystemExit):
                app.publisher_keys(self.env)

    def test_ci_and_previews_do_not_read_publisher_files(self):
        for flag in ("CI", "GITHUB_ACTIONS"):
            with self.assertRaises(SystemExit):
                app.publisher_keys({**self.env, flag: "true"})
        with self.assertRaises(SystemExit):
            app.publisher_keys({**self.env, app.PREVIEW: "1"})
        with patch.object(app.Path, "read_text", side_effect=AssertionError):
            self.assertIsNone(app.publisher_keys({app.PREVIEW: "1", "CI": "true"}))
        with app.compiler_args(None) as args:
            self.assertEqual(args, [])

    def test_compiler_uses_only_a_temporary_file_for_each_desktop_target(self):
        for target in ("linux", "windows", "macos"):
            for debug in (True, False):
                observed = []

                def invoke(
                    args,
                    *,
                    env,
                    cwd,
                    check,
                    debug=debug,
                    target=target,
                    observed=observed,
                ):
                    self.assertEqual(args[1], "run" if debug else "build")
                    self.assertIn(target, args)
                    self.assertEqual(cwd, app.CLIENT)
                    self.assertTrue(check)
                    self.assertNotIn(app.CONFIG, env)
                    self.assertNotIn(self.fake["api_hash"], str(args))
                    if debug:
                        self.assertEqual(env["MB_PYTHON"], sys.executable)
                        self.assertEqual(
                            env["MB_SCRIPT"], str(app.ROOT / "engine/bridge.py")
                        )
                    flags = [
                        a for a in args if a.startswith("--dart-define-from-file=")
                    ]
                    self.assertEqual(len(flags), 1)
                    snapshot = Path(flags[0].split("=", 1)[1])
                    self.assertEqual(json.loads(snapshot.read_text()), self.fake)
                    self.assertNotEqual(snapshot, self.path)
                    observed.append(snapshot)

                with (
                    patch.dict(os.environ, self.env, clear=True),
                    patch.object(app, "TARGET", target),
                    patch.object(app.shutil, "which", return_value="flutter"),
                    patch.object(app.subprocess, "run", side_effect=invoke),
                ):
                    app.compile_flutter(
                        target, debug=debug, python=Path(sys.executable)
                    )
                self.assertEqual(len(observed), 1)
                self.assertFalse(observed[0].exists())

    def test_failed_compile_also_removes_input(self):
        with self.assertRaises(RuntimeError), app.compiler_args(self.fake) as flags:
            scratch = Path(flags[0].split("=", 1)[1])
            self.assertTrue(scratch.is_file())
            raise RuntimeError
        self.assertFalse(scratch.exists())

    def test_probe_rejects_stale_or_wrong_mode_binaries(self):
        for preview, expected in [(False, 0), (True, 3)]:
            env = {app.PREVIEW: "1"} if preview else {}
            for result in (0, 3, 9):
                with (
                    patch.dict(os.environ, env, clear=True),
                    patch.object(
                        app.subprocess,
                        "run",
                        return_value=subprocess.CompletedProcess([], result),
                    ) as run,
                ):
                    if result == expected:
                        app.verify_compiled(self.path)
                    else:
                        with self.assertRaises(SystemExit):
                            app.verify_compiled(self.path)
                    self.assertEqual(run.call_args.args[0][-1], "--check-credentials")


if __name__ == "__main__":
    unittest.main()
