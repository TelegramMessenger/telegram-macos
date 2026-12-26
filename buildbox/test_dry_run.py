import sys
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest


BUILDBOX = Path(__file__).resolve().parent


class DryRunTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.repository = self.root / "telegrammacos"
        self.deploy = self.root / "deploy"
        self.home = self.root / "home"
        self.bin = self.root / "bin"
        self.events = self.root / "events"
        for path in (self.repository / "buildbox", self.repository / "scripts", self.repository / "Telegram-Mac", self.deploy, self.home, self.bin):
            path.mkdir(parents=True)
        for name in ("internal.sh", "preserve-symbols.sh"):
            shutil.copy(BUILDBOX / name, self.repository / "buildbox" / name)
        shutil.copy(BUILDBOX.parent / "scripts/time-step.sh", self.repository / "scripts/time-step.sh")
        with (self.repository / "Telegram-Mac/Info.plist").open("wb") as handle:
            plistlib.dump({"CFBundleVersion": "283700"}, handle)
        log = 'printf "%s %s\\n" "$(basename "$0")" "$*" >> "$EVENTS"\n'
        for name in ("stop-leftover-builds.sh", "free-disk.sh", "verify-build.sh"):
            self.write(self.repository / "buildbox" / name, log)
        self.write(self.repository / "buildbox/build-mac.sh", log + 'mkdir -p "$HOME/build-$1/Telegram.app/Contents/Resources" "$HOME/build-$1/telegrammacos.xcarchive/dSYMs/Telegram.app.dSYM" "$HOME/build-$1/telegrammacos.xcarchive/dSYMs/SharedCore.framework.dSYM"\ntouch "$HOME/build-$1/Telegram.app/Contents/Resources/GoogleService-Info.plist" "$HOME/build-$1.app-size.pending"\n')
        python_log = 'import os, sys\nwith open(os.environ["EVENTS"], "a") as events:\n    events.write(os.path.basename(sys.argv[0]) + " " + " ".join(sys.argv[1:]) + "\\n")\n'
        for name in ("check-update-signing.py", "loom-publish.py"):
            self.write(self.repository / "buildbox" / name, python_log)
        self.write(self.repository / "buildbox/ship-gate.py", python_log + 'print("")\n')
        self.write(self.repository / "buildbox/loom-publish.sh", log)
        self.write(self.deploy / "deploy-Beta.sh", 'printf "deploy %s feed=%s replace=%s\\n" "$1" "${TELEGRAM_FEED_CHANNEL:-}" "${ALLOW_ARCHIVE_REPLACE:-}" >> "$EVENTS"\n')
        self.write(self.deploy / "deploy-Stable.sh", 'printf "deploy stable\\n" >> "$EVENTS"\n')
        self.write(self.bin / "lockf", 'shift 4\nexec "$@"\n')
        self.write(self.bin / "git", 'printf "1234567890abcdef\\n"\n')
        self.env = dict(os.environ, HOME=str(self.home), EVENTS=str(self.events), TELEGRAM_DEPLOY_DIR=str(self.deploy),
                        TELEGRAM_SYMBOLS_ROOT=str(self.root / "symbols"), CI_PROJECT_ID="5", CI_PIPELINE_ID="6", CI_JOB_ID="7",
                        PATH=str(self.bin) + os.pathsep + os.environ["PATH"], SHIP_GATE="telegram")
        for name in ("TELEGRAM_FEED_CHANNEL", "TELEGRAM_DRY_RUN", "TELEGRAM_DRY_RUN_CHANNEL", "TELEGRAM_BUILD_LOCK_HELD", "TELEGRAM_NO_PUBLISH", "SKIP_APPS", "CI"):
            self.env.pop(name, None)

    def write(self, path, body):
        path.write_text("#!/bin/bash\nset -euo pipefail\n" + body if path.suffix != ".py" else body)
        path.chmod(0o755)

    def run_internal(self, tag, **variables):
        result = subprocess.run(["bash", "buildbox/internal.sh", tag], env=dict(self.env, **variables), cwd=self.repository, text=True, capture_output=True)
        events = self.events.read_text().splitlines() if self.events.exists() else []
        return result, events

    def test_a_dry_run_builds_beta_and_deploys_it_only_to_its_own_channel(self):
        result, events = self.run_internal("Beta", TELEGRAM_DRY_RUN="1")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("build-mac.sh Beta", events)
        deploys = [event for event in events if event.startswith("deploy ")]
        self.assertEqual(deploys, ["deploy %s/build-Beta feed=beta-dry replace=1" % self.home])
        self.assertFalse(any(event.startswith("ship-gate.py record") for event in events), events)
        self.assertFalse(any(event.startswith("loom-publish") for event in events), events)
        self.assertTrue((self.root / "symbols/5/6/beta.skipped").is_file())
        self.assertFalse((self.home / "build-Beta.app-size").exists())
        self.assertFalse((self.home / "build-Beta.app-size.pending").exists())

    def test_a_dry_run_channel_can_be_named(self):
        result, events = self.run_internal("Beta", TELEGRAM_DRY_RUN="1", TELEGRAM_DRY_RUN_CHANNEL="beta-dry2")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("deploy %s/build-Beta feed=beta-dry2 replace=1" % self.home, events)

    def test_a_dry_run_refuses_other_channels_before_building(self):
        for tag, variables in (("Stable", {}), ("Beta", {"TELEGRAM_FEED_CHANNEL": "beta-test"})):
            with self.subTest(tag=tag):
                self.events.unlink(missing_ok=True)
                result, events = self.run_internal(tag, TELEGRAM_DRY_RUN="1", **variables)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("deploys only Beta builds", result.stderr)
                self.assertEqual(events, [])

    @unittest.skipUnless(sys.platform == "darwin", "the Beta deploy uses BSD cp -c and PlistBuddy")
    def test_without_a_dry_run_beta_publishes_and_records_as_before(self):
        result, events = self.run_internal("Beta")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("deploy %s/build-Beta feed= replace=" % self.home, events)
        self.assertTrue(any(event.startswith("ship-gate.py record telegram") for event in events), events)


if __name__ == "__main__":
    unittest.main()
