import json
from pathlib import Path
import subprocess
import sys
import unittest


class TelegramDriverTests(unittest.TestCase):
    def drive(self, screen, *steps, flags=()):
        command = [sys.executable, "-B", str(Path(__file__).with_name("drive.py")), screen,
                   "--steps", json.dumps(steps), "--json", *flags]
        reply = subprocess.run(command, capture_output=True, encoding="utf-8", timeout=100)
        self.assertEqual(reply.returncode, 0, reply.stderr)
        return json.loads(reply.stdout)

    def test_photo_rule(self):
        flags = ["--case", "photo", "--state", '{"setting":"contacts"}', "--night", "--rtl", "--reduced-motion", "--size", "410x820"]
        elements = self.drive("settings.privacy.selective", flags=flags)["elements"]
        self.assertTrue(any(row["id"] == "nobody" and row["enabled"] for row in elements))
        report = self.drive("settings.privacy.selective", {"press": "nobody"}, flags=flags)
        self.assertIn("account.selectPrivacyMode", self.calls(report))

    def calls(self, report):
        return [call for step in report["steps"] for effect in step["effects"] for call in effect.get("calls", [])]

    def test_chat_row(self):
        self.assertIn("app.activateRow", self.calls(self.drive("chatlist.list", {"press": "chat-1"})))

    def test_wallet_draft(self):
        report = self.drive("wallet.sendComment", {"type": ["comment", "Dinner"]}, {"press": "public"})
        for step, slot in zip(report["steps"], ["comment", "isPublic"]):
            self.assertIn(slot, [name for effect in step["effects"] for name in effect.get("changed", [])])


if __name__ == "__main__":
    unittest.main()
