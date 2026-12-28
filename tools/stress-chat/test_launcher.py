import json
import os
import signal
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import launcher


class LauncherTests(unittest.TestCase):
    def test_host_request_uses_a_distinct_sample_root_and_waits_for_the_peer(self):
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            app = cache / "Telegram"
            app.touch()
            args = SimpleNamespace(app=app, action="open", count=12, only=["photos"], without=[], hard=False, night=True, channel=True)
            def start(command, env, **kwargs):
                root = Path(command[command.index("--root") + 1])
                peer = command[command.index("--peer") + 1]
                self.assertEqual(root, cache / "sessions" / env["TG_ISOLATED_PROFILE"] / env["TG_ISOLATED_PROFILE"])
                self.assertEqual(peer, "8597704993")
                self.assertEqual(command[command.index("--sample") + 1], str(cache / "seed"))
                self.assertEqual(command[command.index("--open") + 1], "chat.screen")
                self.assertIn("--night", command)
                self.assertEqual(env["TG_OFFLINE_SEED_STRESS_RATE"], "10")
                root.mkdir()
                (root / "stress-peer").write_text(peer)
                return SimpleNamespace(pid=456)
            with patch.multiple(launcher, FARM=None, MAC=False, CACHE=cache, SEED=cache / "seed", STATE=cache / "running.json"), \
                 patch.object(launcher.fixtures, "prepare"), patch.object(launcher.subprocess, "Popen", side_effect=start):
                self.assertEqual(launcher.launch(args, 10), 456)

    def test_discovers_host_outside_farm(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(launcher, "FARM", None), patch.object(launcher, "MAC", False):
            root = Path(folder)
            for config in ("debug", "release"):
                product = root / "packages/TelegramHost/.build/target" / config / ("Telegram.exe" if os.name == "nt" else "Telegram")
                product.parent.mkdir(parents=True)
                with patch.object(launcher, "ROOT", root):
                    product.touch()
                    self.assertEqual(launcher.application(str(product)), product.resolve())
                    if config == "debug":
                        self.assertEqual(launcher.application(None), product)

    def test_missing_app(self):
        with self.assertRaisesRegex(ValueError, "App not found"):
            launcher.application("not-a-telegram-app-7132")

    def test_host_without_console_confirms_requested_chat(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            self.assertFalse(launcher.opened(root, 8597704992))
            (root / "stress-peer").write_text("8597704992")
            self.assertTrue(launcher.opened(root, 8597704992))
            self.assertFalse(launcher.opened(root, 8597704993))

    def test_macos_product_directory_and_binary(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(launcher, "FARM", None), patch.object(launcher, "MAC", True):
            root = Path(folder)
            app = root / "packages/TelegramHost/.build/arm64-apple-macosx/Products/Debug/Telegram gpui.app"
            binary = app / "Contents/MacOS/Telegram"
            binary.parent.mkdir(parents=True)
            binary.touch()
            with patch.object(launcher, "ROOT", root), patch("pathlib.Path.home", return_value=root):
                self.assertEqual(launcher.application(None), app)
                self.assertEqual(launcher.application(str(binary)), app.resolve())

    def test_stale_pid_does_not_stop_another_process(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(launcher, "FARM", None), patch.object(launcher, "CACHE", Path(folder)):
            state = Path(folder) / "running.json"
            session = "stress-0123456789"
            state.write_text(json.dumps(dict(pid=123, marker=session, session=session)))
            with patch.object(launcher, "STATE", state), patch.object(launcher, "process_command", return_value="Telegram"), patch.object(os, "kill") as kill:
                launcher.stop()
                kill.assert_not_called()
                self.assertFalse(state.exists())

    def test_stop_kills_its_app_that_ignores_sigterm(self):
        for exits_after in (1, 2, None):
            with self.subTest(exits_after=exits_after), tempfile.TemporaryDirectory() as folder:
                state = Path(folder) / "running.json"
                session = "stress-0123456789"
                state.write_text(json.dumps(dict(pid=123, marker=session, session=session)))
                sent = []

                def kill(pid, sig):
                    sent.append(sig)
                    if exits_after is None:
                        raise ProcessLookupError

                with patch.multiple(launcher, FARM=None, CACHE=Path(folder), STATE=state), \
                     patch.object(launcher, "process_command", side_effect=lambda pid: "" if len(sent) == exits_after else session), \
                     patch.object(os, "kill", side_effect=kill), patch.object(launcher.time, "sleep"), patch("sys.stderr"):
                    launcher.stop()
                forced = getattr(signal, "SIGKILL", signal.SIGTERM)
                self.assertEqual(sent, [signal.SIGTERM, forced] if exits_after == 2 else [signal.SIGTERM])
                self.assertFalse(state.exists())
