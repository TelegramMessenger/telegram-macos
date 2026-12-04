import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("chat_open_gate", Path(__file__).with_name("chat-open-gate.py"))
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)

METRICS = {phase: dict.fromkeys(gate.METRICS, 1.0) for phase in ("first", "warm")}


class ChatOpenGateTests(unittest.TestCase):
    def test_the_quiet_wait_also_waits_for_builds(self):
        sleeps = []
        builds = iter([["swift-frontend"], ["xcodebuild"], []])
        with patch.object(gate.os, "getloadavg", return_value=(1.0, 1.0, 1.0)), \
                patch.object(gate, "build_processes", side_effect=lambda: next(builds)), \
                patch.object(gate.time, "sleep", side_effect=sleeps.append):
            self.assertEqual(gate.wait_for_quiet(4, 3600, False, 60), 1.0)
        self.assertEqual(sleeps, [60, 60])

    def test_a_build_seen_during_a_side_repeats_the_round(self):
        state = {"runs": 0, "building": False}

        def measure(binary, repo, messages, opens):
            state["runs"] += 1
            if state["runs"] == 2:
                state["building"] = True
            return METRICS

        def builds():
            seen = ["swift-build"] if state["building"] else []
            state["building"] = False
            return seen

        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory, "open.json")
            argv = ["chat-open-gate.py", "base", "change", "--load-limit", "4", "--poll-seconds", "0", "--out", str(out)]
            with patch.object(sys, "argv", argv), patch.object(gate, "measure", side_effect=measure), \
                    patch.object(gate, "build_processes", side_effect=builds), \
                    patch.object(gate.os, "getloadavg", return_value=(1.0, 1.0, 1.0)):
                status = gate.main()
            report = json.loads(out.read_text())
        self.assertEqual(status, 0)
        self.assertEqual(report["retries"], [{"round": 1, "attempt": 1, "side": "change", "loadEnd": 1.0, "buildsSeen": ["swift-build"]}])
        self.assertEqual(len(report["rounds"]), 7)
        self.assertEqual(state["runs"], 7 * 3 + 2)


if __name__ == "__main__":
    unittest.main()
