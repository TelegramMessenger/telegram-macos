import importlib.util
import json
from pathlib import Path
from subprocess import CompletedProcess
import sys
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("scroll_gate", Path(__file__).with_name("scroll-gate.py"))
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


class ScrollGateTests(unittest.TestCase):
    def test_rejects_a_trace_at_the_wrong_refresh_rate(self):
        timed = {**dict.fromkeys(gate.PERFORMANCE[:3] + gate.MEMORY, 1.0), "clockHz": 60, "scrolledScreens": 10}
        fixed = {**dict.fromkeys(gate.PERFORMANCE[3:], 1.0), "fixedFrames": 1056, "fixedScrolledScreens": 10}
        processes = [CompletedProcess([], 0, "\n".join(f"lb {key}={value}" for key, value in metrics.items()), "")
                     for metrics in (timed, fixed)]
        with patch.object(gate.subprocess, "run", side_effect=processes):
            with self.assertRaisesRegex(RuntimeError, "complete 120 Hz trace"):
                gate.measure(Path("base"), "members10k", Path.cwd())

    def test_alternation_and_rejecting_a_memory_regression(self):
        scene = "members10k"
        baseline = dict.fromkeys(gate.METRICS, 1.0)
        candidate = {**baseline, "droppedFling": 0.0, "fixedMainMInstrPerFrame": 0.8}

        with tempfile.TemporaryDirectory() as directory:
            noise = Path(directory, "aa.json")
            result = Path(directory, "ab.json")
            args = ["scroll-gate.py", "base", "--scene", scene]
            with patch.object(gate.os, "getloadavg", return_value=(1.0, 1.0, 1.0)):
                with patch.object(sys, "argv", args + ["--out", str(noise)]), patch.object(gate, "measure", return_value=baseline):
                    self.assertEqual(gate.main(), 0)
                comparison = [*args[:2], "candidate", *args[2:], "--noise", str(noise), "--out", str(result)]
                for memory, expected in [(1.0, 0), (2.0, 1)]:
                    def measure(binary, scene, repo):
                        return baseline if binary.name == "base" else {**candidate, "memoryPeak": memory}

                    with patch.object(sys, "argv", comparison), patch.object(gate, "measure", side_effect=measure) as runs:
                        self.assertEqual(gate.main(), expected)
                    order = [call.args[0].name for call in runs.call_args_list]
                    self.assertEqual(order, ["base", "candidate", "candidate", "base"] * 3 + ["base", "candidate"])
                    report = json.loads(result.read_text())["scenes"][scene]
                    self.assertEqual(len(report["pairs"]), 7)
                    self.assertEqual(report["regressions"], ["memoryPeak"] if expected else [])
                    self.assertEqual(report["improvements"], ["droppedFling", "fixedMainMInstrPerFrame"])
                    self.assertTrue(report["zeroDrops"])


if __name__ == "__main__":
    unittest.main()
