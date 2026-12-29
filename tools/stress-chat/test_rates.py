import json
import runpy
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import glitches
import launcher
import measure


class RateSelectionTests(unittest.TestCase):
    def scenarios(self, default):
        return [(False, None, default), (True, None, [100]),
                (False, 0, [0]), (True, 0, [0]), (True, 10, [10]), (True, 100, [100])]

    def test_open_passes_selected_rate_to_the_host(self):
        cli = Path(launcher.__file__).with_name("stress-chat")
        main = runpy.run_path(str(cli))["main"]
        for hard, rate, expected in self.scenarios([10]):
            with self.subTest(hard=hard, rate=rate), tempfile.TemporaryDirectory() as folder:
                root = Path(folder)
                app = root / "Telegram"
                app.touch()
                argv = [str(cli), "open", "--app", str(app), "--count", "12"]
                if hard:
                    argv.append("--hard")
                if rate is not None:
                    argv.extend(["--rate", str(rate)])
                spawned = []

                def start(command, env, **kwargs):
                    home = Path(command[command.index("--root") + 1])
                    peer = command[command.index("--peer") + 1]
                    home.mkdir()
                    (home / "stress-peer").write_text(peer)
                    spawned.append(int(env["TG_OFFLINE_SEED_STRESS_RATE"]))
                    return SimpleNamespace(pid=456)

                with patch.multiple(launcher, FARM=None, MAC=False, CACHE=root, SEED=root / "seed", STATE=root / "running.json"), \
                     patch.object(launcher.fixtures, "prepare"), patch.object(launcher.subprocess, "Popen", side_effect=start), \
                     patch.object(launcher.shutil, "which", return_value="ps"), patch.object(sys, "argv", argv):
                    main()
                self.assertEqual(spawned, expected)
                self.assertEqual(json.loads((root / "running.json").read_text())["rate"], expected[0])

    def test_measure_rates_match_sessions_and_report(self):
        for hard, rate, expected in self.scenarios([0, 10, 100]):
            with self.subTest(hard=hard, rate=rate), tempfile.TemporaryDirectory() as folder:
                root = Path(folder)
                args = SimpleNamespace(app=root, count=12, only=[], without=[], night=False, channel=False,
                                       hard=hard, rate=rate, compare=None, output=root / "report.json")
                with patch.object(launcher, "MAC", True), patch.object(launcher, "session") as session, \
                     patch.object(measure.time, "sleep"), patch.object(measure, "run_phase", side_effect=lambda *a: {"endpoint_seen": True}):
                    measure.measure(args)
                self.assertEqual([call.args[1] for call in session.call_args_list], expected)
                self.assertEqual(list(json.loads(args.output.read_text())["runs"]), [str(value) for value in expected])

    def test_glitches_rates_match_session_and_trace(self):
        for hard, rate, expected in self.scenarios([10]):
            with self.subTest(hard=hard, rate=rate), tempfile.TemporaryDirectory() as folder:
                root = Path(folder)
                (root / "stress.json").write_text('{"rows": []}')
                args = SimpleNamespace(app=root, count=12, only=[], channel=False, night=False, hard=hard,
                                       rate=rate, replay=None, output=root / "captures")
                with patch.multiple(launcher, MAC=True, SEED=root), patch.object(launcher, "session") as session, \
                     patch.object(glitches.shutil, "which", return_value="ffmpeg"), patch.object(glitches.time, "sleep"), \
                     patch.object(glitches, "gestures", return_value=[]), patch.object(glitches, "analyze") as analyze:
                    glitches.run(args)
                self.assertEqual(session.call_args.args[1], expected[0])
                self.assertEqual(analyze.call_args.args[1]["rate"], expected[0])


if __name__ == "__main__":
    unittest.main()
