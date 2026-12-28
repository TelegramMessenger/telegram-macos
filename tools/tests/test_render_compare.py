import ctypes
import runpy
import sys
import types
import unittest
from pathlib import Path
from unittest.mock import patch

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


class RenderCompareTests(unittest.TestCase):
    def test_even_samples_use_the_median(self):
        self.assertEqual(quantile([10, 30], 0.5), 20)
        self.assertEqual(quantile([30, 10, 30, 10], 0.5), 20)
        self.assertEqual(quantile([10, 20, 30], 0.5), 20)
        self.assertIsNone(quantile([], 0.5))
        self.assertEqual(quantile(list(range(100)), 0.95), 95)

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

        # A genuinely new helper PID absent from `before` still counts from 0.
        app_with_new_helper = types.SimpleNamespace(side="ca", pid=42, measure=lambda: {42: after_good, 99: helper_good})
        self.assertEqual(interval.of(app_with_new_helper, {})["app_instructions"], 150.0)
