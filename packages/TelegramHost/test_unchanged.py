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
            program.write_bytes(b"executable")
            program.chmod(0o755)
            unchanged.finish(record, "before", [out], program)
            self.assertEqual(unchanged.program(record, "before"), str(program))
            self.assertIsNone(unchanged.program(record, "after"))

    def test_missing_program_or_bundle_executable_requires_rebuild(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            record = root / "last-build.json"
            for program in (root / "Telegram", root / "Telegram.app"):
                with self.subTest(program=program):
                    unchanged.finish(record, "before", [], program)
                    self.assertIsNone(unchanged.program(record, "before"))
            binary = root / "Telegram.app/Contents/MacOS/Telegram"
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b"executable")
            binary.chmod(0o755)
            self.assertEqual(unchanged.program(record, "before"), str(root / "Telegram.app"))
            binary.unlink()
            self.assertIsNone(unchanged.program(record, "before"))


if __name__ == "__main__":
    unittest.main()
