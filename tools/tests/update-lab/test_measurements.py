from pathlib import Path
import plistlib
import signal
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import lab


class MeasurementTests(unittest.TestCase):
    def setUp(self):
        self.windows = patch.object(lab, "read_windows", return_value=[])
        self.windows.start()
        self.addCleanup(self.windows.stop)

    def test_sparkle_owned_window_fails_the_acceptance_budget(self):
        row = {"name": "arm64", "passed": True, "seconds": 1, "rss_bytes": 100 << 20, "measurement": {"scope": "process-tree-through-completion", "completed": True, "window_samples": 4, "window_violations": []}}
        candidate = dict(row, measurement=dict(row["measurement"], window_violations=[{"pid": 400, "window_id": 12}]))
        self.assertTrue(any("window" in failure for failure in lab.budget_failures([row], [candidate])))

    def test_process_sampler_records_windows_from_launchd_helpers(self):
        with tempfile.TemporaryDirectory() as temporary:
            host = Path(temporary) / "Host.app"
            (host / "Contents").mkdir(parents=True)
            (host / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "org.test.windows"}))
            rows = {}
            with patch.object(lab, "read_processes", side_effect=lambda: dict(rows)), patch.object(lab, "read_windows", create=True, return_value=[{"pid": 20, "window_id": 7}, {"pid": 999, "window_id": 8}]):
                memory = lab.ProcessMemory({"TG_UPDATE_ARCH_LAB_HOST": str(host)})
                memory.root_pid = 10
                rows[20] = {"ppid": 1, "rss_bytes": 1000, "command": "Updater org.test.windows.telegram-update.current"}
                memory.sample()
                self.assertEqual(memory.window_violations, [{"pid": 20, "window_id": 7}])

    def short_harness(self, sampled_harness):
        with tempfile.TemporaryDirectory() as temporary:
            host = Path(temporary) / "Host.app"
            (host / "Contents").mkdir(parents=True)
            (host / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "org.test.rss"}))
            target = {30: {"ppid": 1, "rss_bytes": 58 << 20, "command": str(host)}}
            rows = dict(target)
            process = SimpleNamespace(pid=10, returncode=None, wait=lambda: None)

            def launch(*args, **kwargs):
                if sampled_harness:
                    rows[10] = {"ppid": 1, "rss_bytes": 61 << 20, "command": "Harness"}
                return process

            metrics = {}
            with patch.object(lab, "read_processes", side_effect=lambda: dict(rows)), patch.object(lab.subprocess, "Popen", side_effect=launch), patch.object(lab.os, "wait4", return_value=(10, 0, SimpleNamespace(ru_maxrss=61 << 20))):
                result = lab.measured_run(["harness"], {"TG_UPDATE_ARCH_LAB_HOST": str(host)}, Path(temporary) / "log", complete=lambda: True, metrics=metrics)
            return result, metrics

    def test_short_harness_peak_includes_the_live_target(self):
        result, metrics = self.short_harness(False)
        self.assertEqual(result[2], 119 << 20)
        self.assertEqual(metrics["overlapping_companion_peak_rss_bytes"], 58 << 20)

    def test_sparse_and_dense_sampling_use_the_same_rss_accounting(self):
        sparse, _ = self.short_harness(False)
        dense, _ = self.short_harness(True)
        self.assertEqual(sparse[2], dense[2])
        self.assertEqual(dense[2], 119 << 20)

    def test_harness_only_measurements_cannot_pass_budgets(self):
        row = {"name": "install", "passed": True, "seconds": 1, "rss_bytes": 1024}
        self.assertTrue(lab.budget_failures([row], [row]))

    def test_unconfirmed_installation_cannot_pass_budgets(self):
        row = {"name": "install", "passed": True, "seconds": 1, "rss_bytes": 1024, "measurement": {"scope": "process-tree-through-completion", "completed": False}}
        self.assertTrue(lab.budget_failures([row], [row]))

    def test_launchd_installer_descendants_and_reparented_helpers_count(self):
        with tempfile.TemporaryDirectory() as temporary:
            host = Path(temporary) / "Target.app"
            (host / "Contents").mkdir(parents=True)
            (host / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "org.test.update"}))
            rows = {
                20: {"ppid": 1, "rss_bytes": 9999, "command": "Autoupdate org.test.update.telegram-update.previous"},
                30: {"ppid": 1, "rss_bytes": 500, "command": str(host / "Contents/MacOS/Target")},
            }
            with patch.object(lab, "read_processes", side_effect=lambda: dict(rows)):
                memory = lab.ProcessMemory({"TG_UPDATE_ARCH_LAB_HOST": str(host)})
                memory.root_pid = 10
                rows.update({
                    10: {"ppid": 100, "rss_bytes": 1000, "command": "Harness"},
                    40: {"ppid": 1, "rss_bytes": 2000, "command": "Autoupdate org.test.update.telegram-update.current"},
                    41: {"ppid": 40, "rss_bytes": 100000, "command": "TelegramUpdateDelta --apply hash App.app"},
                    42: {"ppid": 41, "rss_bytes": 3000, "command": "tar -xf update.tar.xz"},
                    50: {"ppid": 1, "rss_bytes": 9999, "command": "Autoupdate org.test.update.other"},
                })
                memory.sample()
                self.assertEqual(memory.peak_rss_bytes, 106500)
                del rows[10]
                del rows[40]
                rows[41] = dict(rows[41], ppid=1, rss_bytes=200000)
                memory.sample()
                self.assertEqual(memory.peak_rss_bytes, 203500)
                self.assertEqual(set(memory.processes), {10, 30, 40, 41, 42})

    def test_process_snapshot_parses_full_commands_and_kib_rss(self):
        output = " 10 1 2048 /a path/Autoupdate org.test\n 11 10 512 TelegramUpdateDelta --apply hash App.app\n"
        with patch.object(lab.subprocess, "check_output", return_value=output):
            rows = lab.read_processes()
        self.assertEqual(rows[10], {"ppid": 1, "rss_bytes": 2 << 20, "command": "/a path/Autoupdate org.test"})
        self.assertEqual(rows[11]["ppid"], 10)

    def measure(self, complete, timeout=2):
        clock = SimpleNamespace(now=0.0)
        process = SimpleNamespace(pid=10, returncode=None, wait=lambda: None)
        snapshots = []

        def snapshot():
            snapshots.append(clock.now)
            return {10: {"ppid": 100, "rss_bytes": 1 << 20, "command": "Harness"}, 11: {"ppid": 10, "rss_bytes": (200 if clock.now >= 0.2 else 2) << 20, "command": "Autoupdate"}}

        def sleep(seconds):
            clock.now += seconds

        with tempfile.TemporaryDirectory() as temporary:
            metrics = {}
            with patch.object(lab, "read_processes", side_effect=snapshot), patch.object(lab.subprocess, "Popen", return_value=process), patch.object(lab.os, "wait4", return_value=(10, 0, SimpleNamespace(ru_maxrss=1500))) as wait, patch.object(lab.time, "monotonic", side_effect=lambda: clock.now), patch.object(lab.time, "sleep", side_effect=sleep):
                result = lab.measured_run(["harness"], {}, Path(temporary) / "log", timeout=timeout, complete=lambda: complete(clock.now), metrics=metrics)
            self.assertEqual(wait.call_count, 1)
        return result, metrics, snapshots

    def test_measurement_continues_after_harness_exit_until_installation(self):
        result, metrics, snapshots = self.measure(lambda now: now >= 0.3)
        self.assertEqual(result[0], 0)
        self.assertGreaterEqual(result[1], 0.3)
        self.assertEqual(result[2], 201 << 20)
        self.assertFalse(result[3])
        self.assertTrue(metrics["completed"])
        self.assertEqual(metrics["scope"], "process-tree-through-completion")
        self.assertGreaterEqual(max(snapshots), 0.3)

    def test_installer_growth_and_delayed_completion_fail_existing_budgets(self):
        result, metrics, _ = self.measure(lambda now: now >= 0.6)
        baseline = {"name": "delta", "passed": True, "seconds": 0.1, "rss_bytes": 100 << 20, "measurement": metrics}
        candidate = dict(baseline, seconds=result[1], rss_bytes=metrics["sampled_peak_rss_bytes"])
        failures = lab.budget_failures([baseline], [candidate])
        self.assertTrue(any("time budget" in failure for failure in failures))
        self.assertTrue(any("RSS budget" in failure for failure in failures))

    def test_installation_timeout_is_inside_the_measurement(self):
        result, metrics, _ = self.measure(lambda now: False, timeout=0.2)
        self.assertTrue(result[3])
        self.assertGreaterEqual(result[1], 0.2)
        self.assertFalse(metrics["completed"])

    def test_measurement_failure_cannot_fall_back_to_harness_rss(self):
        with tempfile.TemporaryDirectory() as temporary:
            process = SimpleNamespace(pid=10, returncode=None, wait=lambda: None)
            with patch.object(lab, "read_processes", side_effect=[{}, PermissionError("process sampling denied")]), patch.object(lab.subprocess, "Popen", return_value=process), patch.object(lab.os, "killpg") as kill:
                with self.assertRaisesRegex(PermissionError, "sampling denied"):
                    lab.measured_run(["harness"], {}, Path(temporary) / "log")
            kill.assert_called_once_with(10, signal.SIGKILL)


if __name__ == "__main__":
    unittest.main()
