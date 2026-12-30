import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent


class ReportFileTests(unittest.TestCase):
    def test_an_unusable_report_is_named_in_one_line(self):
        cases = ((b"[1,2", "is not valid JSON"), (b"\xff\xfe", "is not UTF-8"), (b"[]", "is not a stress-chat report with a count and runs"),
                 (b"null", "is not a stress-chat report with a count and runs"), (b'{"count": 300}', "is not a stress-chat report with a count and runs"),
                 (b'{"count": 300, "runs": {"10": []}}', "is not a stress-chat report with a count and runs"))
        for data, reason in cases:
            with self.subTest(data=data), tempfile.TemporaryDirectory() as folder:
                report = Path(folder) / "report.json"
                report.write_bytes(data)
                result = subprocess.run([sys.executable, "-B", str(HERE / "check_history.py"), str(report)],
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stderr.decode("utf-8"), f"check_history.py: {report} {reason}\n")

    def test_a_missing_report_is_named_in_one_line(self):
        result = subprocess.run([sys.executable, "-B", str(HERE / "check_history.py"), "/nonexistent/report.json"],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(result.stderr.decode("utf-8"), "check_history.py: /nonexistent/report.json: No such file or directory\n")


if __name__ == "__main__":
    unittest.main()
