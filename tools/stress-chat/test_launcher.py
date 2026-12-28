import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import launcher


class LauncherTests(unittest.TestCase):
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

    def test_stale_pid_does_not_stop_another_process(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(launcher, "FARM", None), patch.object(launcher, "CACHE", Path(folder)):
            state = Path(folder) / "running.json"
            session = "stress-0123456789"
            state.write_text(json.dumps(dict(pid=123, marker=session, session=session)))
            with patch.object(launcher, "STATE", state), patch.object(launcher, "process_command", return_value="Telegram"), patch.object(os, "kill") as kill:
                launcher.stop()
                kill.assert_not_called()
                self.assertFalse(state.exists())
