"""Check the real build.py job selection without launching full app builds."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import build


class FirstBuild(Exception):
    pass


def main_jobs(*arguments, system=None):
    """Stop at the real first Cargo command, after parsing and preflight."""
    path = Path(__file__).resolve()

    def capture(*command, **kwargs):
        if command[:2] != ("cargo", "build"):
            raise AssertionError(f"unexpected first command: {command}")
        raise FirstBuild(command[command.index("--jobs") + 1])

    argv = ["build.py", "--engine", str(path.parent), "--scratch", str(path.parent / "no scratch"), "--unchecked", *arguments]
    with patch.object(sys, "argv", argv), patch.object(build, "SYSTEM", system or build.SYSTEM), \
         patch.object(build, "GRAMMARS", path), patch.object(build, "inputs", return_value=None), patch.object(build, "run", capture), patch.dict(os.environ):
        try:
            build.main()
        except FirstBuild as stopped:
            return stopped.args[0]
    raise AssertionError("build.py never reached Cargo")


def call_jobs(*arguments):
    """Use the actual call-engine launcher and capture its job argument."""
    with tempfile.TemporaryDirectory() as scratch:
        library = Path(scratch) / "lib" / "call_engine.fixture"
        library.parent.mkdir()
        library.touch()
        recorded = []

        def capture(*command, **kwargs):
            recorded.append(command[command.index("--jobs") + 1])

        with patch.object(build, "call_library", return_value=library), patch.object(build, "run", capture):
            if build.call_engine(*arguments) != library.parent:
                raise AssertionError("wrong call library folder")
        if len(recorded) != 1:
            raise AssertionError(f"expected exactly one call engine build, got {recorded}")
        return recorded[0]


class BuildJobsTests(unittest.TestCase):
    def counts(self, process=None, affinity=None, machine=12):
        return patch.multiple(os, process_cpu_count=process, sched_getaffinity=affinity,
                              cpu_count=lambda: machine, create=True)

    def test_explicit_jobs_override_available_cpu_count(self):
        with self.counts(process=lambda: 2):
            self.assertEqual(main_jobs("--jobs", "7"), 7)

    def test_non_positive_jobs_are_refused_before_building(self):
        for value in ("0", "-1"):
            with self.subTest(value=value), self.assertRaises(SystemExit) as refused:
                main_jobs("--jobs", value)
            self.assertEqual(refused.exception.code, 2)

    def test_python_process_count_is_preferred(self):
        def forbidden(_):
            raise AssertionError("process_cpu_count already supplied the count")

        with self.counts(process=lambda: 3, affinity=forbidden, machine=12):
            self.assertEqual(main_jobs(), 3)

    def test_older_python_uses_affinity(self):
        with self.counts(affinity=lambda pid: {3, 7}, machine=12):
            self.assertEqual(main_jobs(), 2)

    def test_absent_affinity_on_windows_preserves_existing_default(self):
        with self.counts(machine=8):
            self.assertEqual(main_jobs(system="Windows"), 8)

    def test_reported_modern_count_is_used_on_windows(self):
        with self.counts(process=lambda: 4, machine=8):
            self.assertEqual(main_jobs(system="Windows"), 4)

    def test_unavailable_process_count_falls_back(self):
        def unavailable(*_):
            raise OSError("no process CPU count")

        for process, affinity in ((lambda: None, None), (unavailable, None),
                                  (None, unavailable), (None, lambda _: set())):
            with self.subTest(process=process, affinity=affinity), self.counts(process=process, affinity=affinity, machine=5):
                self.assertEqual(main_jobs(), 5)

    def test_unknown_counts_still_allow_one_job(self):
        with self.counts(machine=None):
            self.assertEqual(main_jobs(), 1)

    def test_call_engine_default_uses_available_cpu_count(self):
        with self.counts(process=lambda: 3, machine=12):
            self.assertEqual(call_jobs(), 3)

    def test_explicit_call_engine_jobs_are_not_clamped(self):
        with self.counts(process=lambda: 2, machine=12):
            self.assertEqual(call_jobs(7), 7)

    @unittest.skipUnless(sys.platform == "linux" and shutil.which("taskset") and hasattr(os, "sched_getaffinity"),
                         "needs Linux process affinity and taskset")
    def test_linux_child_respects_real_process_affinity(self):
        cpu = min(os.sched_getaffinity(0))
        if (os.cpu_count() or 1) <= 1:
            self.skipTest("needs more than one machine CPU to distinguish the defaults")
        environment = os.environ.copy()
        environment.pop("PYTHON_CPU_COUNT", None)
        command = ["taskset", "-c", str(cpu), sys.executable, "-B", str(Path(__file__).resolve()), "--probe"]
        observed = json.loads(subprocess.run(command, env=environment, check=True, text=True, capture_output=True).stdout)
        print(f"actual taskset child: {observed}")
        self.assertEqual(observed["affinity"], [cpu])
        self.assertGreater(observed["machine"], len(observed["affinity"]))
        self.assertEqual(observed["explicit"], 7)
        self.assertEqual(observed["jobs"], len(observed["affinity"]))


if __name__ == "__main__":
    if sys.argv[1:] == ["--probe"]:
        print(json.dumps({"machine": os.cpu_count(), "affinity": sorted(os.sched_getaffinity(0)),
                          "jobs": main_jobs(), "explicit": main_jobs("--jobs", "7")}))
    else:
        unittest.main()
