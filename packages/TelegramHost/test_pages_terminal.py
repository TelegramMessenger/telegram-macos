import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).with_name("pages.py").resolve()

DRIVER = '''
import json, os, pathlib, runpy, subprocess, sys, threading
real = subprocess.Popen
lock = threading.Lock()
fixture = pathlib.Path(os.environ["PAGE_TEST_FIXTURE"]).resolve()

class ObservedProcess(real):
    def __init__(self, args, *more, **options):
        if pathlib.Path(args[0]).resolve() != fixture:
            raise AssertionError(args)
        super().__init__([sys.executable, "-B", str(fixture), *args[1:]], *more, **options)

    def wait(self, *args, **kwargs):
        code = super().wait(*args, **kwargs)
        with lock, open(os.environ["PAGE_TEST_STATUS"], "a", encoding="utf-8") as handle:
            handle.write(json.dumps([self.pid, code]) + "\\n")
        return code

subprocess.Popen = ObservedProcess
script = sys.argv[1]
sys.argv = sys.argv[1:]
runpy.run_path(script, run_name="__main__")
'''

FIXTURE = '''
import json, os, pathlib, sys, time
args = sys.argv[1:]
requests = [json.loads(line) for line in pathlib.Path(args[args.index("--pages") + 1]).read_text(encoding="utf-8").splitlines()]
case = os.environ["PAGE_TEST_CASE"]
theme = "day" if "--day" in args else "night"
def say(text):
    print(text, file=sys.stderr, flush=True)

def interrupt(fragment):
    print(fragment, end="", file=sys.stderr, flush=True)
    os._exit(17)

say('page-ready {"actions":[],"unavailable":[]}')
if case in ("zero", "zero-hang"):
    say("page-end")
    if case == "zero-hang":
        time.sleep(10)
    sys.exit(0)
if case == "page-crash":
    say("page-opens " + requests[0]["id"])
    os._exit(17)
for page in requests[:1] if case == "partial" or case.startswith("between") else requests:
    if case == "cut-open" and page["id"] == "second" and requests[0]["id"] == "first":
        interrupt("page-opens sec")
    say("page-opens " + page["id"])
    if case == "cut-shown" and page["id"] == "second":
        interrupt('page-shown {"controls":["Save')
    if case == "source-location":
        path = pathlib.Path(__file__).parent / "source tree" / "packages" / "Code.swift"
        say((str(path) if theme == "day" else path.as_posix()) + ":42:7: error: cannot load settings")
    if case == "noisy" and page["id"] == "a":
        say("x" * 32000)
        say("libEGL warning\\n" * 4000)
        say("reading preferences failed")
    if case == "flood" and page["id"] == "a":
        while True:
            say("libEGL warning\\n" * 100)
            time.sleep(.001)
    if case == "sample":
        seeded = os.environ.get("TG_OFFLINE_SEED_MESSAGES") == "1"
        controls = [] if page["click"] else ["Open"]
        say("page-shown " + json.dumps({"answer": "Message Lab" if seeded else "ordinary", "controls": controls}))
    else:
        say('page-shown {"answer":"no controls","controls":[]}')
    if case == "cut-close" and page["id"] == "second":
        interrupt("page-closed sec")
    say("page-closed " + page["id"])
if case.startswith("between") and len(requests) > 1:
    if case == "between-hang":
        time.sleep(10)
    os._exit(0 if case == "between-clean" else 17)
say("page-end")
if case == "noisy":
    say("trailing message\\n" * 20000)
if case == "abnormal":
    os._exit(17)
if case == "hang":
    time.sleep(10)
if case == "normal":
    time.sleep(.25)
    (pathlib.Path(os.environ["PAGE_TEST_RECEIPTS"]) / theme).write_text("exit 0")
'''


class TerminalExitTests(unittest.TestCase):
    def run_survey(self, case, names=("sample",), *flags):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            fixture = root / "Telegram.py"
            fixture.write_text(FIXTURE, encoding="utf-8")
            driver = root / "driver.py"
            driver.write_text(DRIVER, encoding="utf-8")
            screens = root / "Fixture.resources/Loom/screens.json"
            screens.parent.mkdir(parents=True)
            screens.write_text(json.dumps([{"id": name} for name in names]), encoding="utf-8")
            status = root / "status.jsonl"
            status.touch()
            receipts = root / "receipts"
            receipts.mkdir()
            env = dict(os.environ, PAGE_TEST_CASE=case, PAGE_TEST_FIXTURE=str(fixture),
                       PAGE_TEST_STATUS=str(status), PAGE_TEST_RECEIPTS=str(receipts))
            script = SCRIPT
            if case == "source-location":
                script = root / "source tree" / "packages" / "TelegramHost" / SCRIPT.name
                script.parent.mkdir(parents=True)
                script.write_bytes(SCRIPT.read_bytes())
            command = [sys.executable, "-B", str(driver), str(script), "--program", str(fixture),
                       "--click", "--jobs", "1", "--limit", "2", *flags]
            result = subprocess.run(command, env=env, capture_output=True, text=True, timeout=20)
            statuses = {}
            for line in status.read_text(encoding="utf-8").splitlines():
                pid, code = json.loads(line)
                self.assertEqual(statuses.setdefault(pid, code), code)
            finished = sorted(file.name for file in receipts.iterdir())
            return result, list(statuses.values()), finished

    def test_page_crashes_can_fail_the_command_after_printing_the_table(self):
        names = ("first", "second")
        previous, _, _ = self.run_survey("page-crash", names)
        result, _, _ = self.run_survey("page-crash", names, "--fail-on-crash-or-hang")
        self.assertEqual(previous.returncode, 0, previous.stderr)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("second\t-\tcrashes", result.stdout)
        self.assertEqual(result.stdout, previous.stdout)

    def test_a_page_keeps_its_sample_across_job_counts_and_clicks(self):
        names = ("chatlist.list", "poll.results")
        for jobs in ("1", "2"):
            with self.subTest(jobs=jobs), patch.dict(os.environ, {"TG_OFFLINE_SEED_MESSAGES": "0"}):
                result, _, _ = self.run_survey("sample", names, "--jobs", jobs)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip().splitlines()[1:], ["chatlist.list\tOpen\tordinary", "poll.results\tOpen\tMessage Lab"])

    def test_normal_terminal_marker_waits_for_actual_exit(self):
        result, statuses, finished = self.run_survey("normal")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("sample\t-\tno controls", result.stdout)
        self.assertEqual(statuses, [0, 0, 0, 0])
        self.assertEqual(finished, ["day", "night"])

    def test_long_lines_and_output_after_the_end_do_not_hide_the_answer(self):
        result, statuses, _ = self.run_survey("noisy", ("a", "b"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("a\t-\terror reading preferences failed\nb\t-\tno controls", result.stdout)
        self.assertEqual(statuses, [0, 0, 0, 0])

    def test_source_locations_under_a_checkout_with_spaces_are_normalized(self):
        result, statuses, _ = self.run_survey("source-location")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip().splitlines(), [
            "Page\tControl\tAnswer", "sample\t-\terror Code.swift:42:7: error: cannot load settings",
        ])
        self.assertEqual(statuses, [0, 0])

    def test_a_noisy_hang_restarts_at_the_next_page(self):
        result, statuses, _ = self.run_survey("flood", ("a", "b"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("a\t-\thangs\nb\t-\tno controls", result.stdout)
        self.assertEqual(len(statuses), 6)
        self.assertEqual(statuses.count(0), 4)

    def test_nonzero_terminal_exit_is_not_a_successful_survey(self):
        result, statuses, _ = self.run_survey("abnormal")
        self.assertEqual(result.returncode, 1)
        self.assertIn("ended with 17 after page-end", result.stderr)
        self.assertNotIn("Page\tControl\tAnswer", result.stdout)
        self.assertEqual(statuses, [17, 17])

    def test_terminal_marker_without_exit_is_not_a_successful_survey(self):
        result, statuses, _ = self.run_survey("hang")
        self.assertEqual(result.returncode, 1)
        self.assertIn("didn't exit after page-end", result.stderr)
        self.assertNotIn("Page\tControl\tAnswer", result.stdout)
        self.assertEqual(len(statuses), 2)
        self.assertTrue(all(status != 0 for status in statuses))

    def test_page_crash_remains_in_the_survey_table(self):
        result, statuses, _ = self.run_survey("page-crash")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("sample\t-\tcrashes", result.stdout)
        self.assertEqual(statuses, [17, 17])

    def test_interrupted_markers_resume_from_the_last_complete_line(self):
        for case, answer in (("cut-open", "no controls"), ("cut-shown", "crashes"), ("cut-close", "crashes")):
            with self.subTest(case=case):
                result, statuses, _ = self.run_survey(case, ("first", "second", "third"))
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip().splitlines(), [
                    "Page\tControl\tAnswer", "first\t-\tno controls",
                    f"second\t-\t{answer}", "third\t-\tno controls",
                ])
                self.assertCountEqual(statuses, [17, 0, 17, 0] * 2 if case == "cut-open" else [17, 17, 0, 0, 0, 0])

    def test_partial_terminal_batch_with_good_exit_remains_resumable(self):
        result, statuses, _ = self.run_survey("partial", ("a", "b"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("a\t-\tno controls\nb\t-\tno controls", result.stdout)
        self.assertEqual(statuses, [0] * 8)

    def test_interruption_between_pages_remains_resumable(self):
        result, statuses, _ = self.run_survey("between", ("a", "b"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("a\t-\tno controls\nb\t-\tno controls", result.stdout)
        self.assertCountEqual(statuses, [17, 0, 17, 0] * 2)

    def test_strict_status_keeps_worker_failures_between_pages_after_recovery(self):
        for case, expected in (("between", 1), ("between-hang", 1), ("between-clean", 0), ("partial", 0)):
            with self.subTest(case=case):
                result, statuses, _ = self.run_survey(case, ("a", "b"), "--fail-on-crash-or-hang")
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertEqual(result.stdout.strip().splitlines(), [
                    "Page\tControl\tAnswer", "a\t-\tno controls", "b\t-\tno controls",
                ])
                self.assertEqual(len(statuses), 8)
                self.assertEqual(statuses.count(0), 4 if expected else 8)

    def test_terminal_marker_without_progress_still_fails(self):
        result, statuses, _ = self.run_survey("zero")
        self.assertEqual(result.returncode, 1)
        self.assertIn("made no page progress", result.stderr)
        self.assertEqual(len(statuses), 2)

    def test_terminal_marker_without_progress_does_not_wait_for_hanging_child(self):
        result, statuses, _ = self.run_survey("zero-hang")
        self.assertEqual(result.returncode, 1)
        self.assertIn("made no page progress", result.stderr)
        self.assertEqual(len(statuses), 2)
        self.assertTrue(all(status != 0 for status in statuses))


if __name__ == "__main__":
    unittest.main()
