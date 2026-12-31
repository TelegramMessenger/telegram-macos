import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent


class ReportFileTests(unittest.TestCase):
    def check_report(self, data, returncode, reason=None):
        with tempfile.TemporaryDirectory() as folder:
            report = Path(folder) / "report.json"
            report.write_bytes(data)
            result = subprocess.run([sys.executable, "-B", str(HERE / "check_history.py"), str(report)],
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            self.assertEqual(result.returncode, returncode, result.stderr)
            if reason is not None:
                self.assertEqual(result.stderr.decode("utf-8"), f"check_history.py: {report} {reason}\n")

    def test_an_unusable_report_is_named_in_one_line(self):
        invalid_shape = "is not a stress-chat report with a count and runs"
        cases = ((b"[1,2", "is not valid JSON"), (b"\xff\xfe", "is not UTF-8"), (b"[]", invalid_shape),
                 (b"null", invalid_shape), (b'{"count": 300}', invalid_shape),
                 (b'{"count": "300", "runs": {}}', invalid_shape))
        for data, reason in cases:
            with self.subTest(data=data):
                self.check_report(data, 2, reason)

    def test_a_malformed_run_is_named_in_one_line(self):
        up = {"endpoint_seen": True, "min_id": 1}
        for run, reason in (
            ([], "an invalid run"),
            ({"up": {"endpoint_seen": True}}, "an invalid up measurement"),
            ({"up": up, "down": {"endpoint_seen": True, "max_id": "301"}}, "an invalid down measurement"),
        ):
            with self.subTest(run=run):
                data = json.dumps({"count": 300, "runs": {"10": run}}).encode()
                self.check_report(data, 2, f"has {reason} for rate '10'")

    def test_valid_runs_still_check_arrivals(self):
        for max_id, returncode in ((301, 0), (None, 1)):
            with self.subTest(max_id=max_id):
                run = {"up": {"endpoint_seen": True, "min_id": 1},
                       "down": {"endpoint_seen": True, "max_id": max_id}}
                self.check_report(json.dumps({"count": 300, "runs": {"10": run, "100": run}}).encode(), returncode)

    def test_oldest_endpoint_requires_observed_first_message(self):
        for first in (299, None):
            with self.subTest(first=first):
                run = {"up": {"endpoint_seen": True, "min_id": first},
                       "down": {"endpoint_seen": True, "max_id": 301}}
                self.check_report(json.dumps({"count": 300, "runs": {"10": run, "100": run}}).encode(), 1)

    def test_a_missing_report_is_named_in_one_line(self):
        result = subprocess.run([sys.executable, "-B", str(HERE / "check_history.py"), "/nonexistent/report.json"],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(result.stderr.decode("utf-8"), "check_history.py: /nonexistent/report.json: No such file or directory\n")


if __name__ == "__main__":
    unittest.main()
