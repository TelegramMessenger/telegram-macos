import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import measure


class HistoryReportTests(unittest.TestCase):
    def setUp(self):
        self.good = {"up": {"endpoint_seen": True, "min_id": 1}, "down": {"endpoint_seen": True, "max_id": 312}}

    def check_history(self, *reports):
        script = Path(__file__).with_name("check_history.py")
        with tempfile.TemporaryDirectory() as folder:
            paths = []
            for name, runs in reports:
                path = Path(folder) / name
                path.write_text(json.dumps({"count": 300, "runs": runs}))
                paths.append(path)
            return subprocess.run([sys.executable, "-B", script, *paths], capture_output=True, text=True, timeout=30)

    def test_passing_report_cannot_hide_a_failed_traversal(self):
        complete = ("good.json", {"10": self.good, "100": self.good})
        stopped = ("stopped.json", {"10": dict(self.good, up={"endpoint_seen": False, "min_id": 12})})
        for reports in ((stopped, complete), (complete, stopped)):
            with self.subTest(first=reports[0][0]):
                result = self.check_history(*reports)
                self.assertEqual(result.returncode, 1)
                self.assertIn("Stopped at #12", result.stderr)
                self.assertIn("stopped.json", result.stderr)

    def test_both_rates_are_required_but_can_come_from_different_reports(self):
        low, high = ("low.json", {"10": self.good}), ("high.json", {"100": self.good})
        self.assertEqual(self.check_history(low, high).returncode, 0)
        missing = self.check_history(low)
        self.assertEqual(missing.returncode, 1)
        self.assertIn("No measurement for rate 100", missing.stderr)


class MeasurementTests(unittest.TestCase):
    def test_percentiles_drops_and_counters(self):
        def frame(t, n):
            return [t, 0, 0, 0, [], [], 0, 1, {"loom": {"painted": n}, "rows": [[n, 10]]}]
        result = measure.summarize([{"samples": [frame(t / 120, i + 1) for i, t in enumerate([0, 1, 2, 3, 6])]}])
        self.assertEqual([result[key] for key in ("p50_ms", "p95_ms", "p99_ms", "dropped_120hz")], [8.33, 25, 25, 2])
        self.assertEqual(result["loom"], {"painted": 4})
        self.assertEqual(measure.seconds("1:03.45"), 63.45)

    def test_compare(self):
        old = {"p95_ms": 10, "dropped_120hz": 0, "rss_mib": 50, "window_size": [1440, 900]}
        new = {"p95_ms": 9, "dropped_120hz": 5, "rss_mib": 55, "window_size": [1440, 900]}
        self.assertEqual(measure.comparison(old, new), {"p95_ms": "-10.0%", "dropped_120hz": "+5.00", "rss_mib": "+10.0%"})
        self.assertEqual(measure.compare_phase(old, new, "rest"), "faster")
        self.assertEqual(measure.compare_phase(dict(old, endpoint_seen=True), dict(new, endpoint_seen=False), "up"), "incomplete")
        self.assertEqual(measure.compare_phase(dict(old, endpoint_seen=True), dict(new, endpoint_seen=True), "up"), "faster")
        self.assertEqual(measure.compare_phase(dict(old, endpoint_seen=True), dict(new, endpoint_seen=True, full_history=False), "down"), "incomplete")

    def window_group(self, width=1440, height=900, left=0, step=0.02):
        return {"samples": [[i * step, 0, 0, 0, [], [], 0, 1, {
            "bounds": [left, 20, 600, 400, width, height], "loom": {"renders": i}, "rows": [[1, 1]]
        }] for i in range(3)]}

    def test_measurement_rejects_non_increasing_or_non_finite_ticks(self):
        for times in ((0.0, 0.03, 0.01), (0.0, 0.03, 0.03),
                      (0.0, float("nan"), 0.01), (0.0, float("inf"), 0.01),
                      (0.0, "0.03", 0.01), (0.0, True, 1.01)):
            with self.subTest(times=times):
                group = self.window_group()
                for sample, value in zip(group["samples"], times):
                    sample[0] = value
                for stale in (False, True):
                    with self.subTest(stale=stale):
                        group["samples"][1][6] = int(stale)
                        with self.assertRaisesRegex(ValueError, "timestamp"):
                            measure.summarize([group])

    def test_independent_gestures_may_restart_their_clocks(self):
        first = self.window_group(step=0.01)
        second = self.window_group(step=0.02)
        numbers = measure.summarize([first, second])
        self.assertEqual((numbers["intervals"], numbers["p95_ms"]), (4, 20))

    def test_compare_window_size(self):
        old = measure.summarize([self.window_group()])
        moved = measure.summarize([self.window_group(left=25, step=0.01)])
        self.assertEqual(measure.compare_phase(old, moved, "rest"), "faster")
        for width, height in ((720, 900), (1440, 450)):
            smaller = measure.summarize([self.window_group(width, height, step=0.01)])
            with self.assertRaisesRegex(ValueError, "different window sizes"):
                measure.compare_phase(old, smaller, "rest")
        self.assertEqual(old.pop("window_size"), [1440, 900])
        with self.assertRaisesRegex(ValueError, "window size"):
            measure.compare_phase(old, moved, "rest")

    def test_measurement_rejects_mixed_sampler_sources(self):
        presentation = self.window_group(step=0.01)
        headless = self.window_group(step=0.02)
        for sample in headless["samples"]:
            sample[8]["headless"] = True
        self.assertEqual(measure.summarize([presentation])["source"], "presentation sampler")
        self.assertEqual(measure.summarize([headless])["source"], "headless sampler")
        for groups in ([headless, presentation], [presentation, headless]):
            with self.subTest(groups=groups), self.assertRaisesRegex(ValueError, "Sampler source changed"):
                measure.summarize(groups)
        mixed = self.window_group()
        mixed["samples"][1][8]["headless"] = True
        with self.assertRaisesRegex(ValueError, "Sampler source changed"):
            measure.summarize([mixed])

    def test_resize_during_measurement(self):
        group = self.window_group()
        group["samples"][1][8]["bounds"][4] = 720
        with self.assertRaisesRegex(ValueError, "Window size changed"):
            measure.summarize([group])
        with self.assertRaisesRegex(ValueError, "Window size changed"):
            measure.summarize([self.window_group(), self.window_group(height=450)])

    def test_output_cannot_overwrite_the_baseline_through_another_name(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(measure.launcher, "CACHE", Path(folder)):
            baseline = Path(folder) / "old.json"
            baseline.write_text("{}")
            default = Path(folder) / "measure.json"
            fallback = Path(folder) / "comparison.json"
            self.assertEqual(measure.report_path(None, baseline), default)
            os.link(baseline, default)
            with self.assertRaisesRegex(ValueError, "separate file"):
                measure.report_path(default, baseline)
            self.assertEqual(measure.report_path(None, baseline), fallback)
            os.link(baseline, fallback)
            with self.assertRaisesRegex(ValueError, "separate file"):
                measure.report_path(None, baseline)

    def test_compare_requires_matching_photo_workloads(self):
        history = dict(count=8, only=["photos"], without=[], channel=False, hard=False, night=False)
        phase = dict(p95_ms=10, window_size=[800, 600], endpoint_seen=True)
        runs = {"0": {action: phase for action in ("rest", "up", "down")}}
        with tempfile.TemporaryDirectory() as folder, patch.object(measure.launcher, "MAC", True), \
             patch.object(measure.launcher, "session") as session, patch.object(measure.time, "sleep"), \
             patch.object(measure, "run_phase", side_effect=lambda *args: phase.copy()):
            base, out = Path(folder) / "base.json", Path(folder) / "new.json"
            args = SimpleNamespace(**history, app=folder, rate=0, compare=base, output=out)
            for original, current in ((0, None), (2, 2), (0, 2), (2, None), (2, 8), (None, None), (None, 2)):
                with self.subTest(original=original, current=current):
                    saved = dict(history, runs=runs)
                    if original is not None:
                        saved["photo_pool"] = original
                    base.write_text(json.dumps(saved))
                    out.write_text("keep")
                    args.photo_pool = current
                    session.reset_mock()
                    if original == (current or 0):
                        measure.measure(args)
                        report = json.loads(out.read_text())
                        self.assertEqual(report["photo_pool"], original)
                        for action in ("rest", "up", "down"):
                            self.assertEqual(report["runs"]["0"][action]["comparison"], "unchanged")
                    else:
                        with self.assertRaisesRegex(ValueError, "photo"):
                            measure.measure(args)
                        session.assert_not_called()
                        self.assertEqual(out.read_text(), "keep")

    def test_compare_rejects_interrupted_report_before_launch(self):
        history = dict(count=300, only=[], without=[], channel=False, hard=False, night=False)
        with tempfile.TemporaryDirectory() as folder:
            baseline = Path(folder) / "old.json"
            baseline.write_text(json.dumps(dict(history, photo_pool=0, runs={"10": {"rest": {"p95_ms": 10}}})))
            args = SimpleNamespace(**history, app=Path(folder), compare=baseline, output=Path(folder) / "new.json", rate=10)
            with patch.object(measure.launcher, "MAC", True), patch.object(measure.launcher, "stop"), \
                 patch.object(measure.launcher, "launch", side_effect=AssertionError("unexpected launch")):
                with self.assertRaisesRegex(ValueError, "rate 10.*up"):
                    measure.measure(args)
                run = {action: {"p95_ms": 10} for action in ("rest", "up", "down")}
                baseline.write_text(json.dumps(dict(history, photo_pool=0, runs={"10": run})))
                with self.assertRaisesRegex(ValueError, "window size"):
                    measure.measure(args)

    def test_compare_checks_saved_intervals_for_all_selected_rates_before_launch(self):
        history = dict(count=300, only=[], without=[], channel=False, hard=False, night=False)
        sparse = dict(p95_ms=20.0, window_size=[800, 600], endpoint_seen=True)
        phase = dict(sparse, p50_ms=20, p99_ms=20, sampler_p95_ms=8.3)
        runs = {rate: dict.fromkeys(("rest", "up", "down"), phase) for rate in ("0", "10", "100")}
        with tempfile.TemporaryDirectory() as folder, patch.object(measure.launcher, "MAC", True), \
             patch.object(measure.launcher, "session") as session, patch.object(measure.time, "sleep"), \
             patch.object(measure, "run_phase", side_effect=lambda *args: phase.copy()):
            base, out = Path(folder) / "base.json", Path(folder) / "new.json"
            args = SimpleNamespace(**history, app=folder, compare=base, output=out, rate=None)
            out.write_text("keep")
            for intervals in (dict(p50_ms=-20), dict(p50_ms=21), dict(p99_ms=19), dict(p99_ms=float("inf")),
                              dict(sampler_p95_ms=0), dict(p95_ms=None), dict(p95_ms=True), dict(p95_ms="20"),
                              dict(p95_ms=float("nan")), dict(p95_ms=10 ** 350), dict(p95_ms=0)):
                with self.subTest(intervals=intervals):
                    runs["100"]["down"] = dict(sparse, **intervals)
                    base.write_text(json.dumps(dict(history, photo_pool=0, runs=runs)))
                    with self.assertRaisesRegex(ValueError, "rate 100.*down"):
                        measure.measure(args)
                    session.assert_not_called()
                    self.assertEqual(out.read_text(), "keep")
            args.rate = 0
            measure.measure(args)
            session.assert_called_once_with(args, 0)
            self.assertEqual(json.loads(out.read_text())["runs"]["0"]["down"]["comparison"], "unchanged")

    def test_compare_needs_an_arrival_on_the_return_to_a_live_edge(self):
        history = dict(count=300, only=[], without=[], channel=False, hard=False, night=False)
        def run(last, p95):
            phase = dict(p95_ms=p95, window_size=[1440, 900])
            return dict(rest=phase, up=dict(phase, endpoint_seen=True), down=dict(phase, endpoint_seen=True, max_id=last))

        with tempfile.TemporaryDirectory() as folder, patch.object(measure.launcher, "MAC", True), \
             patch.object(measure.launcher, "session"), patch.object(measure.time, "sleep"):
            baseline, output = Path(folder) / "old.json", Path(folder) / "new.json"
            for rate, old, new, expected in ((10, 301, 300, "incomplete"), (100, 300, 301, "incomplete"),
                                             (10, 301, 302, "faster"), (0, 300, 300, "faster")):
                baseline.write_text(json.dumps(dict(history, photo_pool=0, runs={str(rate): run(old, 20)})))
                args = SimpleNamespace(**history, app=Path(folder), compare=baseline, output=output, rate=rate)
                with self.subTest(rate=rate, old=old, new=new), patch.object(measure, "run_phase", side_effect=run(new, 10).values()):
                    measure.measure(args)
                    result = json.loads(output.read_text())["runs"][str(rate)]
                    self.assertEqual(result["down"]["comparison"], expected)
                    self.assertEqual("change" in result["down"], expected == "faster")
                    self.assertEqual(result["up"]["comparison"], "faster")

    def test_stale_and_headless_are_distinct(self):
        samples = [[i / 120, 0, 0, 0, [], [], int(i == 1), 1, {"headless": True, "loom": {"renders": i}, "rows": []}] for i in range(3)]
        numbers = measure.summarize([{"samples": samples}])
        self.assertEqual(numbers["source"], "headless sampler")
        self.assertEqual(numbers["intervals"], 1)
        self.assertEqual(numbers["dropped_120hz"], 1)

    def test_each_fling_needs_a_fresh_interval(self):
        good = self.window_group(step=0.01)
        stalled = self.window_group(step=0.1)
        for sample in stalled["samples"][1:]:
            sample[6] = 1
        for groups in ([good, stalled], [stalled, good]):
            with self.subTest(stalled_first=groups[0] is stalled), self.assertRaisesRegex(ValueError, "fresh"):
                measure.summarize(groups)
        stalled["samples"][-1][6] = 0
        numbers = measure.summarize([good, stalled])
        self.assertEqual((numbers["intervals"], numbers["p95_ms"]), (3, 200))

    def test_rust_draws(self):
        result = measure.rust_draws(["9.rows,chromeHover,ix\tscroll\t1.0\t2.0", "1.data,pane\tupdate\t1.0\t5",
                                     "9.rows,chromeHover,ix\tmotion\t1.0\t1.7"])
        self.assertEqual(result, dict(all=3, history=2, history_ms=3.7, reasons={"scroll": 1, "motion": 1}))

    def test_rust_draws_finds_adjacent_history_slots(self):
        result = measure.rust_draws([
            "9434.2816.48.15.4.menuMotion,rows,chromeHover,senderLoading,ix,live\tscroll\t1.0\t2.0",
            "9.menuMotion,focus,ix,live,rows,chromeHover\tscroll\t1.0\t0.5",
            "9.data,rows,height,scrollY,firstRow,chromeHover\tupdate\t1.0\t5",
            "9.arrows,chromeHover,ix\tupdate\t1.0\t5",
            "9.rows,chromeHovered,ix\tupdate\t1.0\t5",
        ])
        self.assertEqual(result, dict(all=5, history=2, history_ms=2.5, reasons={"scroll": 2}))

    def test_loading_interval(self):
        pending = ValueError("tgdev: not_found: Element history not found.")
        with patch.object(measure.launcher, "dev", side_effect=[pending, {"samples": [1]}]), patch.object(measure.time, "sleep"):
            self.assertEqual(measure.fling()["retries"], 1)
        with patch.object(measure.launcher, "dev", side_effect=ValueError("device unavailable")):
            with self.assertRaisesRegex(ValueError, "device unavailable"):
                measure.fling()

    def test_interrupted_gesture_with_samples_is_not_a_completed_run(self):
        for mode in ("stress-rest", "stress-measure", "stress-turn"):
            reply = dict(self.window_group(step=0.01), ok=True, interrupted=True)
            with self.subTest(mode=mode), patch.object(measure.launcher, "dev", return_value=reply) as dev:
                with self.assertRaisesRegex(ValueError, "interrupted"):
                    measure.fling(mode=mode)
                dev.assert_called_once()
        complete = dict(self.window_group(step=0.01), ok=True, interrupted=False)
        with patch.object(measure.launcher, "dev", return_value=complete):
            self.assertEqual(measure.fling()["samples"], complete["samples"])

    def test_endpoints_without_capture_geometry(self):
        meta = {"rows": [[291, 300], [301, 301]], "offset": 0}
        frame = [0, 0, 0, 0, [], [], 0, 1, meta]
        self.assertIn(300, measure.visible_ids(meta))
        self.assertTrue(measure.endpoint([frame], "down", 301))
        self.assertFalse(measure.endpoint([frame], "up", 301))

    def test_endpoint_of_album_with_new_messages(self):
        album = [291, 10, 300, 0, 0, 0, 0, False, 300]
        frame = [0, 110, 110, 0, [], [], 0, 1, {"rows": [album], "offset": 110, "loom": {"renders": 0}}]
        self.assertFalse(measure.endpoint([frame], "down", 300))
        frame[8]["offset"] = 0
        self.assertTrue(measure.endpoint([frame], "down", 300))
        self.assertFalse(measure.endpoint([frame], "up", 300))
        self.assertEqual(measure.summarize([{"samples": [frame, [0.01, *frame[1:]]]}])["max_id"], 300)
