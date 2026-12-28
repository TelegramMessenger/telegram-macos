import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).with_name("beta-notes.py")
spec = importlib.util.spec_from_file_location("beta_notes", SCRIPT)
notes = importlib.util.module_from_spec(spec)
spec.loader.exec_module(notes)


class BetaNotesTests(unittest.TestCase):
    def repository(self, directory, messages):
        def git(*arguments):
            subprocess.run(["git", "-C", directory] + list(arguments), check=True, capture_output=True)
        git("init", "-q")
        git("config", "user.name", "test")
        git("config", "user.email", "test@example.com")
        for index, message in enumerate(messages):
            (Path(directory) / "file").write_text(str(index))
            git("add", "file")
            git("commit", "-q", "-m", message)

    def run_script(self, directory):
        result = subprocess.run([sys.executable, "-I", str(SCRIPT), directory], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def test_a_push_lists_every_changelog_since_the_last_bump(self):
        with tempfile.TemporaryDirectory() as directory:
            self.repository(directory, [
                "Bump the build number to 1\n\nChangelog:\n- Shipped in the previous beta",
                "Fix the widget crash\n\nChangelog:\nFixed:\n- Widgets no longer crash on hover",
                "Refactor without a changelog",
                "Bump the build number to 2\n\nChangelog:\nNew:\n- Widgets draw in their own process\nFixed:\n- Dictator updates from Applications\n- Widgets no longer crash on hover",
            ])
            output = self.run_script(directory)
        self.assertNotIn("previous beta", output)
        self.assertEqual(output, "New:\n• Widgets draw in their own process\n\nFixed:\n• Widgets no longer crash on hover\n• Dictator updates from Applications\n")

    def test_a_push_without_a_changelog_gives_nothing(self):
        with tempfile.TemporaryDirectory() as directory:
            self.repository(directory, ["Bump the build number to 1", "Some fix", "Bump the build number to 2"])
            self.assertEqual(self.run_script(directory), "")

    def test_without_an_earlier_bump_only_the_pushed_commit_counts(self):
        with tempfile.TemporaryDirectory() as directory:
            self.repository(directory, ["Old work\n\nChangelog:\n- Old item", "Bump the build number to 7\n\nChangelog:\n* Faster widgets\n1. Better colours"])
            self.assertEqual(self.run_script(directory), "• Faster widgets\n• Better colours\n")

    def test_bullets_trailers_and_limits(self):
        message = "Subject\n\nChangelog:\n• One\n-   Two  \n\nCo-Authored-By: Someone <a@b.c>\n" + "\n".join("- item %d" % index for index in range(100)) + "\n- " + "x" * 1000
        output = notes.collect([message])
        lines = output.splitlines()
        self.assertEqual(lines[:2], ["• One", "• Two"])
        self.assertNotIn("Co-Authored-By", output)
        self.assertEqual(sum(1 for line in lines if line.startswith("• ")), notes.MAX_ITEMS)
        self.assertLessEqual(len(output), notes.MAX_TOTAL)
        self.assertTrue(all(len(line) <= notes.MAX_LINE + 2 for line in lines))

    def test_since_the_last_published_build_keeps_items_of_skipped_pushes(self):
        with tempfile.TemporaryDirectory() as directory:
            self.repository(directory, [
                "Bump the build number to 1\n\nChangelog:\n- Shipped",
                "Bump the build number to 2\n\nChangelog:\n- Dictator only push, Telegram skipped\n\nDeploy: dictator",
                "Bump the build number to 3\n\nChangelog:\n- Telegram change\n\nSkip-Deploy: dictator",
            ])
            published = subprocess.run(["git", "-C", directory, "rev-parse", "HEAD~2"], capture_output=True, text=True).stdout.strip()
            self.assertEqual(self.run_script(directory), "• Telegram change\n")
            expected = "• Dictator only push, Telegram skipped\n• Telegram change\n"
            result = subprocess.run([sys.executable, "-I", str(SCRIPT), directory, "--since", published], capture_output=True, text=True)
            self.assertEqual(result.stdout, expected)
            environment = dict(os.environ, BETA_NOTES_SINCE=published)
            result = subprocess.run([sys.executable, "-I", str(SCRIPT), directory], capture_output=True, text=True, env=environment)
            self.assertEqual(result.stdout, expected)
            environment = dict(os.environ, BETA_NOTES_SINCE="0" * 40)
            result = subprocess.run([sys.executable, "-I", str(SCRIPT), directory], capture_output=True, text=True, env=environment)
            self.assertEqual(result.stdout, "• Telegram change\n")

    def test_usage(self):
        result = subprocess.run([sys.executable, "-I", str(SCRIPT)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 64)

    def test_replace_outputs_only_the_release_note_as_written(self):
        with tempfile.TemporaryDirectory() as directory:
            self.repository(directory, [
                "Bump the build number to 1\n\nChangelog:\n- Shipped",
                "Skipped beta\n\nChangelog:\nFixed:\n- Older fixes",
                "Bump the build number to 2\n\nChangelog:\nA single release note.\n\nChangelog-Mode: replace",
            ])
            self.assertEqual(self.run_script(directory), "A single release note.\n")

    def test_replace_in_an_earlier_commit_does_not_override_the_release(self):
        messages = [
            "Earlier push\n\nChangelog:\nEarlier note\n\nChangelog-Mode: replace",
            "Current push\n\nChangelog:\n- Current note",
        ]
        self.assertEqual(notes.collect(messages), "• Earlier note\n• Current note")

    def test_item_limit_drops_empty_sections(self):
        message = "Changelog:\nNew:\n" + "".join(f"- {i}\n" for i in range(40)) + "Fixed:\n- Crash"
        result = notes.collect([message])
        self.assertNotIn("Fixed:", result)
        self.assertTrue(result.endswith("• 39"))

        message_with_room = "Changelog:\nNew:\n" + "".join(f"- {i}\n" for i in range(39)) + "Fixed:\n- Crash\n- Ignored"
        result_with_room = notes.collect([message_with_room])
        self.assertTrue(result_with_room.endswith("Fixed:\n• Crash"))

    def test_section_separators_count_toward_total(self):
        base = "Changelog:\nA:\n" + "".join("- " + chr(97 + i) * 300 + "\n" for i in range(12)) + "B:\n- " + "y" * 300 + "\nC:\n- "
        over = notes.collect([base + "z" * 49])
        self.assertLessEqual(len(over), notes.MAX_TOTAL)
        self.assertNotIn("C:", over)
        exact = notes.collect([base + "z" * 48])
        self.assertEqual(len(exact), notes.MAX_TOTAL)
        self.assertTrue(exact.endswith("• " + "z" * 48))


if __name__ == "__main__":
    unittest.main()
