import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("chat_update_gate", Path(__file__).with_name("chat-update-gate.py"))
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)

COMBO = "standard/ordinary/w50"
REACTION = {"mainMInstr": 6.5, "processMInstr": 11.9, "wallMs": 2.6}
INCOMING = {"mainMInstr": 9.4, "processMInstr": 17.6, "wallMs": 2.0}


def parsed(events):
    return {"events": events, "counters": {name: {"caCommits": 2.0} for name in events}, "anchors": []}


class ChatUpdateGateTests(unittest.TestCase):
    def gate(self, change_events, base_events=None, ab=True):
        base_events = base_events if base_events is not None else {"reaction": REACTION, "incoming": INCOMING}

        def run(route, combo, timing_only, timeout):
            events = change_events if route[0].name == "change" else base_events
            return parsed({name: dict(metrics) for name, metrics in events.items()})

        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory, "gate.json")
            argv = ["chat-update-gate.py", "base"] + (["change"] if ab else []) + ["--ignore-builds", "--out", str(out)]
            with patch.object(sys, "argv", argv), patch.object(gate, "run", side_effect=run), \
                    patch.object(gate.os, "getloadavg", return_value=(1.0, 1.0, 1.0)):
                status = gate.main()
            return status, json.loads(out.read_text())

    def test_identical_sides_pass_with_nothing_missing(self):
        status, report = self.gate({"reaction": REACTION, "incoming": INCOMING})
        self.assertEqual(status, 0)
        self.assertEqual(report["missing"], [])
        self.assertEqual(report["regressions"], [])
        self.assertEqual(sorted(report["summary"][COMBO]["incoming"]), ["mainMInstr", "processMInstr", "wallMs"])

    def test_a_change_that_no_longer_prints_an_event_fails(self):
        status, report = self.gate({"reaction": REACTION})
        self.assertEqual(status, 1)
        self.assertEqual(report["regressions"], [])
        self.assertIn(f"{COMBO}:incoming.mainMInstr missing in " + ", ".join(f"change round {index}" for index in range(1, 8)), report["missing"])
        self.assertEqual(len([entry for entry in report["missing"] if ":incoming." in entry]), 3)

    def test_a_change_that_drops_a_gated_metric_fails(self):
        status, report = self.gate({"reaction": REACTION, "incoming": {"mainMInstr": 9.4, "wallMs": 2.0}})
        self.assertEqual(status, 1)
        self.assertEqual([entry.split(" missing")[0] for entry in report["missing"]], [f"{COMBO}:incoming.processMInstr"])
        self.assertNotIn("processMInstr", report["summary"][COMBO]["incoming"])

    def test_an_event_only_the_change_prints_fails(self):
        status, report = self.gate({"reaction": REACTION, "incoming": INCOMING, "incoming-renamed": INCOMING})
        self.assertEqual(status, 1)
        self.assertEqual(len([entry for entry in report["missing"] if ":incoming-renamed." in entry]), 3)
        self.assertTrue(all("missing in base round 1" in entry for entry in report["missing"]))

    def test_a_suite_with_no_gated_event_fails_also_in_an_aa_run(self):
        status, report = self.gate({}, base_events={}, ab=False)
        self.assertEqual(status, 1)
        self.assertEqual(report["missing"], [f"{COMBO}: no gated event"])

    def test_a_build_seen_during_a_side_repeats_the_round(self):
        building = {"now": False, "runs": 0}

        def run(route, combo, timing_only, timeout):
            if timing_only:
                building["runs"] += 1
                if building["runs"] == 1:
                    building["now"] = True
            return parsed({"reaction": dict(REACTION)})

        def builds():
            seen = ["xcodebuild"] if building["now"] else []
            building["now"] = False
            return seen

        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory, "gate.json")
            argv = ["chat-update-gate.py", "base", "change", "--poll-seconds", "0", "--out", str(out)]
            with patch.object(sys, "argv", argv), patch.object(gate, "run", side_effect=run), \
                    patch.object(gate, "build_processes", side_effect=builds), \
                    patch.object(gate.os, "getloadavg", return_value=(1.0, 1.0, 1.0)):
                status = gate.main()
            report = json.loads(out.read_text())
        self.assertEqual(status, 0)
        self.assertEqual(report["retries"], [{"round": 1, "attempt": 1, "side": "base", "loadEnd": 1.0, "buildsSeen": ["xcodebuild"]}])
        self.assertEqual(len(report["rounds"]), 7)
        self.assertEqual(building["runs"], 7 * 3 + 1)

    def test_a_round_keeps_retrying_while_builds_interrupt_it_within_the_wait(self):
        state = {"runs": 0, "building": False}

        def run(route, combo, timing_only, timeout):
            if timing_only:
                state["runs"] += 1
                state["building"] = state["runs"] <= 5
            return parsed({"reaction": dict(REACTION)})

        def builds():
            seen = ["swift-frontend"] if state["building"] else []
            state["building"] = False
            return seen

        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory, "gate.json")
            argv = ["chat-update-gate.py", "base", "--poll-seconds", "0", "--out", str(out)]
            with patch.object(sys, "argv", argv), patch.object(gate, "run", side_effect=run), \
                    patch.object(gate, "build_processes", side_effect=builds), \
                    patch.object(gate.os, "getloadavg", return_value=(1.0, 1.0, 1.0)):
                status = gate.main()
            report = json.loads(out.read_text())
        self.assertEqual(status, 0)
        self.assertEqual([entry["attempt"] for entry in report["retries"]], [1, 2, 3, 4, 5])
        self.assertEqual(len(report["rounds"]), 7)

    def test_the_quiet_wait_polls_once_a_minute_for_up_to_an_hour_by_default(self):
        sleeps = []
        loads = iter([5.0, 5.0, 1.0])
        with patch.object(gate.os, "getloadavg", side_effect=lambda: (next(loads), 0.0, 0.0)), \
                patch.object(gate, "build_processes", return_value=[]), patch.object(gate.time, "sleep", side_effect=sleeps.append):
            self.assertEqual(gate.wait_for_quiet(4, 3600, False, 60), 1.0)
        self.assertEqual(sleeps, [60, 60])
        parser_defaults = {action.dest: action.default for action in gate_parser_actions()}
        self.assertEqual(parser_defaults["wait_seconds"], 3600)
        self.assertEqual(parser_defaults["poll_seconds"], 60)


def gate_parser_actions():
    captured = []

    def capture(self, *args, **kwargs):
        captured.extend(self._actions)
        raise SystemExit(0)

    with patch.object(gate.argparse.ArgumentParser, "parse_args", capture), patch.object(sys, "argv", ["chat-update-gate.py", "base", "--out", "x"]):
        try:
            gate.main()
        except SystemExit:
            pass
    return captured


if __name__ == "__main__":
    unittest.main()
