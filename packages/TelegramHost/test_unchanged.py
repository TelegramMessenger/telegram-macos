import json
import tempfile
import unittest
from pathlib import Path

import unchanged


class ProgramRecordTests(unittest.TestCase):
    def test_rejects_malformed_record_shapes(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            record = root / "last-build.json"
            for payload in [
                None,
                [],
                "text",
                {"inputs": "before", "folders": None, "outputs": "out", "program": "/bin/app"},
                {"inputs": "before", "folders": [123], "outputs": "out", "program": "/bin/app"},
                {"inputs": "before", "folders": [str(root)], "outputs": "out", "program": None},
            ]:
                record.write_text(json.dumps(payload), encoding="utf-8")
                self.assertIsNone(unchanged.program(record, "before"))

    def test_returns_program_when_record_matches(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            out = root / "out"
            out.mkdir()
            record = root / "last-build.json"
            program = out / "Telegram"
            unchanged.finish(record, "before", [out], program)
            self.assertEqual(unchanged.program(record, "before"), str(program))
            self.assertIsNone(unchanged.program(record, "after"))


if __name__ == "__main__":
    unittest.main()
