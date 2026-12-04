import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "tools/loom-equiv"


class ScreenEquivalenceCommandTests(unittest.TestCase):
    def test_generic_fixtures_use_the_active_plural_rules_and_compare_typed_calls(self):
        screen = "calls.joinvoicechat"
        counts = [0, 1, 2, 5, 21]
        key = "Chat.VoiceChat.JoinLink.Participants"
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            russian = folder / "ru.strings"
            strings = {key + "_" + form: form + " %d" for form in ["ZeroValueHolder", "one", "few", "many", "other"]}
            strings["Chat.VoiceChat.JoinLink.Title"] = "Unformatted %@"
            russian.write_bytes(plistlib.dumps(strings))
            (folder / (screen + ".json")).write_text(json.dumps([
                {"name": str(n), "state": {"participants": n}, "events": {"primary": []}} for n in counts
            ]))
            imported = "chat.header.restarttopic"
            (folder / (imported + ".json")).write_text(json.dumps([{"name": "default"}]))
            result = subprocess.run([TOOL, "check", screen, imported, "--base", "HEAD", "--fixtures", folder, "--russian-strings", russian],
                                    cwd=ROOT, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
            self.assertIn(screen + ": 0 differences", result.stdout)
            self.assertIn(imported + ": 0 differences", result.stdout)
            header = json.loads((ROOT / ".build/loom-equiv/current" / (imported + ".json")).read_bytes())
            tap = header["cases"]["default | en | UTC | Day | 320"]["interactions"]["tap restart-topic"]
            self.assertEqual(tap["calls"], [{"name": "chatHeader.restartTopic", "args": []}])
            current = ROOT / ".build/loom-equiv/current" / (screen + ".json")
            snapshot = json.loads(current.read_bytes())
            forms = ["ZeroValueHolder", "one", "few", "many", "one"]
            for n, form in zip(counts, forms):
                case = snapshot["cases"][f"{n} | ru | UTC | Day | 320"]
                self.assertEqual(case["title"], "Unformatted %@")
                self.assertIn(form + " " + str(n), json.dumps(case["tree"]))
                self.assertEqual(case["interactions"]["event primary"]["calls"], [{"name": "ui.done", "args": [True]}])
            english = snapshot["cases"]["0 | en | UTC | Day | 320"]
            self.assertIn("no one joined yet", json.dumps(english["tree"]))
            english["interactions"]["event primary"]["calls"][0]["args"] = [1]
            wrong = folder / "wrong.json"
            wrong.write_text(json.dumps(snapshot))
            diff = subprocess.run([TOOL, "diff", current, wrong], capture_output=True, text=True)
            self.assertEqual(diff.returncode, 1)
            self.assertIn("event primary / calls / 0 / args / 0", diff.stdout)
            self.assertIn("1 difference", diff.stdout)


if __name__ == "__main__":
    unittest.main()
