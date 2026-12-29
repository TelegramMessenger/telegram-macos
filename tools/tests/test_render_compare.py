import ctypes
import runpy
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

SCRIPT = Path(__file__).resolve().parents[1] / "render-compare" / "render-compare"


def load_module():
    fake_apps = types.SimpleNamespace(
        NAMES={"ca": "Core Animation", "gpui": "gpui"},
        SIDES=("ca", "gpui"),
        App=object,
    )

    class FakeSystem:
        def mach_timebase_info(self, pointer):
            struct = pointer._obj
            struct.numer = 1
            struct.denom = 1
            return 0

    with patch.dict(sys.modules, {"apps": fake_apps}), patch.object(ctypes, "CDLL", return_value=FakeSystem()):
        return runpy.run_path(str(SCRIPT), run_name="render_compare")


MODULE = load_module()
FIELDS = MODULE["FIELDS"]
Interval = MODULE["Interval"]
quantile = MODULE["quantile"]


def sample(**changes):
    values = dict.fromkeys(FIELDS, 0)
    values.update(changes)
    return values


def cost(app, *args, **kwargs):
    return dict.fromkeys(("app_cpu", "app_instructions", "total_instructions", "app_cycles", "total_cycles"),
                         100 if app.side == "ca" else 10)


class RenderCompareTests(unittest.TestCase):
    def test_even_samples_use_the_median(self):
        self.assertEqual(quantile([10, 30], 0.5), 20)
        self.assertEqual(quantile([30, 10, 30, 10], 0.5), 20)
        self.assertEqual(quantile([10, 20, 30], 0.5), 20)
        self.assertIsNone(quantile([], 0.5))
        self.assertEqual(quantile(list(range(100)), 0.95), 95)

    def test_compare_ratios_only_for_matching_windows_in_each_group(self):
        main = MODULE["main"]
        state = dict(visible=True, width=1100, height=720, scale=2, hz=60, space="sRGB")
        scenes = ["chat-list-fling", "idle", "chat-fling", "connecting"]

        def app(side, bundle, *args, **kwargs):
            return types.SimpleNamespace(side=side, bundle=bundle, ask=Mock(return_value=next(states)), wait=Mock(), stop=Mock())

        def watch(app, *args):
            return {"frames": 2 if app.side == "ca" else 4}

        with tempfile.TemporaryDirectory() as folder, patch.dict(main.__globals__, App=app, run=cost, watch=watch, window_server=Mock(),
                output=Mock(return_value="test"), time=Mock(), apps=Mock()), patch("os.getloadavg", return_value=(0, 0, 0), create=True):
            args = ["render-compare", "--ca", "ca", "--gpui", "gpui", "--out", folder, "--runs", "1", "--scenes", ",".join(scenes)]
            for group, change, headings in ((None, {}, 1), (0, {"width": 1000}, 2), (0, {"height": 700}, 2),
                                            (1, {"hz": 120}, 3), (2, {"scale": 1}, 2)):
                with self.subTest(change=change), patch("builtins.print") as printed:
                    states = (state | (change if i == group and side == "gpui" else {})
                              for i in range(3) for side in ("ca", "gpui"))
                    with patch.object(sys, "argv", args):
                        main()
                    for text in ((Path(folder) / "result.md").read_text(), "\n".join(call.args[0] for call in printed.call_args_list)):
                        self.assertEqual(text.count("can't be compared"), int(bool(change)))
                        self.assertEqual(text.count("Core Animation:"), headings)
                        for scene, pair in zip(scenes, (0, 0, 1, 2)):
                            section = text.split(f"### {scene}:")[1].split("### ")[0]
                            self.assertIn("10.0 (10.0 to 10.0)", section)
                            self.assertEqual("0.10x" in section, pair != group)
                            if scene != "idle":
                                self.assertEqual("2.00x" in section, pair != group)

    def test_only_compare_costs_when_both_watched_scenes_change(self):
        compare = MODULE["compare"]
        options = types.SimpleNamespace(size=(1100, 720), chats=400, runs=1, seconds=4)
        moving = [[0, 1, "a"], [20, 21, "b"], [40, 41, "c"]]
        still = [[0, 1, "white"], [20, 21, "white"]]

        def app(side, *args, **kwargs):
            def ask(command, **request):
                if command == "state":
                    return {"hz": 60}
                if "watch" in request:
                    return {"tick": 0.001, "frames": moving if side == "ca" else candidate,
                            "times": [step["at"] * 1000 for step in request["steps"]]}
            return types.SimpleNamespace(side=side, ask=ask, wait=Mock(), stop=Mock())

        with patch.dict(compare.__globals__, App=app, run=cost, window_server=Mock(), conditions=Mock(return_value=("", "", True)),
                        time=Mock(), apps=Mock()), patch("os.getloadavg", return_value=(0, 0, 0), create=True), patch("builtins.print"):
            for candidate in ([], still, moving):
                with self.subTest(candidate=candidate):
                    report, data, _ = compare(["chat-list-fling", "idle"], {"ca": None, "gpui": None}, None, Path("."), options)
                    self.assertIn("0.10x", report[2])
                    if candidate == moving:
                        self.assertIn("0.10x", report[1])
                    else:
                        self.assertNotIn("0.10x", report[1])
                        self.assertNotIn("0.00x", report[1])
                        self.assertIn("10.0 (10.0 to 10.0)", report[1])
                        watched = data["chat-list-fling"]["pictures"]["gpui"][0]
                        self.assertEqual(watched["frames"], 0 if candidate else None)
                        self.assertIn("nothing changes" if candidate else "capture", watched["gone"])

    def test_another_instance_of_the_same_app_is_not_an_idle_helper(self):
        app = MODULE["App"].__new__(MODULE["App"])
        app.bundle, app.pid, app.side = Path("/tmp/Release build/Telegram.app"), 42, "ca"
        binary = app.bundle / "Contents/MacOS/Telegram"
        listing = (f"  42 {binary}\n  43 {app.bundle}/Contents/XPCServices/Photo.xpc/Contents/MacOS/Photo\n"
                   f"  44 {app.bundle}.other/Contents/MacOS/Telegram\n")
        interval = Interval.__new__(Interval)
        interval.gpu = {}
        costs = {42: 10, 43: 2, 45: 108}

        def measure(processes):
            with patch.dict(app.measure.__globals__, output=lambda *args: processes, usage=lambda pid: sample()):
                interval.before = {app.side: app.measure()}
            with patch.dict(app.measure.__globals__, output=lambda *args: processes, usage=lambda pid: sample(user=costs[pid] * 1_000_000)):
                return interval.of(app, {})["app_cpu"]

        self.assertAlmostEqual(measure(listing), 12)
        with self.assertRaisesRegex(SystemExit, "another.*45"):
            measure(listing + f"  45 {binary}\n")

    def test_process_identity_is_preserved_across_the_interval(self):
        interval = Interval.__new__(Interval)
        interval.gpu = {}
        main_before = sample(started=10, instructions=900_000_000)
        main_after = sample(started=10, instructions=1_000_000_000)
        helper_before = sample(started=20, instructions=500_000_000)
        helper_after = sample(started=20, instructions=520_000_000)
        interval.before = {"ca": {42: main_before, 99: helper_before}}
        for name, after_map, pid in (
            ("helper disappeared", {42: main_after}, 99),
            ("helper PID reused", {42: main_after, 99: sample(started=30, instructions=10_000_000)}, 99),
            ("main PID reused", {42: sample(started=30, instructions=10_000_000), 99: helper_after}, 42),
        ):
            with self.subTest(case=name):
                app = types.SimpleNamespace(side="ca", pid=42, measure=lambda m=after_map: m)
                with self.assertRaisesRegex(SystemExit, f"process {pid}"):
                    interval.of(app, {})
        app = types.SimpleNamespace(side="ca", pid=42, measure=lambda: {42: main_after, 99: helper_after})
        self.assertEqual(interval.of(app, {})["app_instructions"], 120.0)
        app.measure = lambda: {42: main_after, 99: helper_after, 100: sample(started=40, instructions=50_000_000)}
        self.assertEqual(interval.of(app, {})["app_instructions"], 170.0)

    def test_incomplete_process_samples_are_rejected(self):
        interval = Interval.__new__(Interval)
        interval.gpu = {}

        before_good = sample(instructions=900_000_000)
        after_good = sample(instructions=1_000_000_000)
        helper_good = sample(instructions=50_000_000)

        for name, before_map, after_map in (
            ("missing before main", {42: None}, {42: after_good}),
            ("missing after main", {42: before_good}, {42: None}),
            ("missing before helper", {42: before_good, 99: None}, {42: after_good, 99: helper_good}),
            ("missing after helper", {42: before_good, 99: helper_good}, {42: after_good, 99: None}),
        ):
            with self.subTest(case=name):
                interval.before = {"ca": before_map}
                app = types.SimpleNamespace(side="ca", pid=42, measure=lambda m=after_map: m)
                with self.assertRaisesRegex(SystemExit, "could not measure process"):
                    interval.of(app, {})

        interval.before = {"ca": {42: before_good}}
        app = types.SimpleNamespace(side="ca", pid=42, measure=lambda: {42: after_good})
        self.assertEqual(interval.of(app, {})["app_instructions"], 100.0)

        app_with_new_helper = types.SimpleNamespace(side="ca", pid=42, measure=lambda: {42: after_good, 99: helper_good})
        self.assertEqual(interval.of(app_with_new_helper, {})["app_instructions"], 150.0)
