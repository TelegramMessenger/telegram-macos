import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest


BUILDBOX = Path(__file__).resolve().parent


class PreserveSymbolsTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.project = self.root / "checkout"
        self.build = self.root / "build-Beta"
        self.project.mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.symbols = self.root / "persistent-symbols"
        self.env = dict(os.environ, TELEGRAM_SYMBOLS_ROOT=str(self.symbols),
                        CI_PROJECT_ID="42", CI_PIPELINE_ID="100", CI_JOB_ID="200",
                        PATH=str(self.bin) + os.pathsep + os.environ["PATH"])
        self.write_script(self.bin / "git", "printf '1234567890abcdef\\n'\n")
        for name in ("Telegram.app.dSYM", "SharedCore.framework.dSYM", "TelegramShare.appex.dSYM"):
            dwarf = self.build / "telegrammacos.xcarchive/dSYMs" / name / "Contents/Resources/DWARF/image"
            dwarf.parent.mkdir(parents=True)
            dwarf.write_bytes(name.encode())
        plist = self.build / "Telegram.app/Contents/Resources/GoogleService-Info.plist"
        plist.parent.mkdir(parents=True)
        plist.write_text("test-plist")

    def write_script(self, path, body):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("#!/bin/bash\nset -euo pipefail\n" + body)
        path.chmod(0o755)

    def preserve(self, action, env=None):
        return subprocess.run(["bash", str(BUILDBOX / "preserve-symbols.sh"), action,
                               str(self.build), str(self.project), "Beta"],
                              env=env or self.env, text=True, capture_output=True)

    def collect(self, env=None):
        for action in ("prepare", "collect"):
            result = self.preserve(action, env)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def bundles(self):
        return list(self.symbols.glob("42/100/beta/*"))

    def test_preserved_bundle_survives_checkout_cleanup_and_next_build(self):
        result = self.collect()
        bundle, = self.bundles()
        source = self.build / "telegrammacos.xcarchive/dSYMs"
        self.assertTrue((source / "Telegram.app.dSYM").is_dir())
        self.assertTrue((source / "SharedCore.framework.dSYM").is_dir())
        self.assertIn("no GitLab symbols artifact", result.stdout)
        self.assertGreater(int((bundle / "dsyms-size-kib.txt").read_text()), 0)
        shutil.rmtree(self.project)
        shutil.rmtree(self.build)
        self.assertEqual((bundle / "commit.txt").read_text().strip(), "1234567890abcdef")
        self.assertEqual((bundle / "GoogleService-Info.plist").read_text(), "test-plist")
        self.assertEqual(len(list((bundle / "telegrammacos.xcarchive/dSYMs").glob("*.dSYM"))), 3)

    def test_clone_fallback_keeps_originals_and_cleans_partial_copy(self):
        self.write_script(self.bin / "cp", '''
if [ "$1" = -cR ]; then
    mkdir -p "$3"
    touch "$3/partial-clone"
    exit 50
fi
exec /bin/cp "$@"
''')
        self.collect()
        bundle, = self.bundles()
        self.assertFalse((bundle / "telegrammacos.xcarchive/dSYMs/partial-clone").exists())
        self.assertTrue((self.build / "telegrammacos.xcarchive/dSYMs/Telegram.app.dSYM").is_dir())

    def test_copy_failure_retains_originals_without_publishing_partial_bundle(self):
        self.write_script(self.bin / "cp", '''
case "$*" in
    *telegrammacos.xcarchive/dSYMs*) exit 50 ;;
esac
exec /bin/cp "$@"
''')
        self.assertEqual(self.preserve("prepare").returncode, 0)
        result = self.preserve("collect")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(list((self.symbols / "42/100/beta").iterdir()), [])
        self.assertTrue((self.build / "telegrammacos.xcarchive/dSYMs/Telegram.app.dSYM").is_dir())

    def test_multiple_attempts_and_manual_collections_have_distinct_bundles(self):
        self.collect()
        self.collect(dict(self.env, CI_JOB_ID="201"))
        self.assertEqual(len(self.bundles()), 2)
        manual_env = {key: value for key, value in self.env.items() if key not in
                      ("CI_JOB_ID", "CI_PROJECT_ID", "CI_PIPELINE_ID")}
        self.collect(manual_env)
        self.collect(manual_env)
        self.assertEqual(len(list(self.symbols.glob("*/manual/beta/*"))), 2)

    def worker_fixture(self):
        script = self.root / "symbols.sh"
        script.write_text((BUILDBOX / "symbols.sh").read_text().replace(
            '$HOME/telegram-build.lock', '$TEST_LOCK_ROOT/telegram-build.lock'))
        self.write_script(self.bin / "lockf", '''
printf 'locked\\n' >> "$EVENTS"
shift 4
exec "$@"
''')
        self.write_script(self.root / "deploy/deploy-symbols.sh", '''
test "$TELEGRAM_BUILD_LOCK_HELD" = 1
test -d "$1/telegrammacos.xcarchive/dSYMs/Telegram.app.dSYM"
printf '%s\\n' "$1" >> "$EVENTS"
''')
        env = dict(self.env, TEST_LOCK_ROOT=str(self.root), EVENTS=str(self.root / "events"),
                   TELEGRAM_DEPLOY_DIR=str(self.root / "deploy"))
        env.pop("TELEGRAM_BUILD_LOCK_HELD", None)
        return script, env

    def test_worker_reads_only_matching_pipeline_under_machine_lock(self):
        self.collect()
        self.collect(dict(self.env, CI_JOB_ID="201"))
        self.collect(dict(self.env, CI_PIPELINE_ID="99", CI_JOB_ID="150"))
        shutil.rmtree(self.project)
        script, env = self.worker_fixture()
        result = subprocess.run(["bash", str(script), "beta"], env=env, cwd=self.root,
                                text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        events = (self.root / "events").read_text().splitlines()
        self.assertEqual(events[0], "locked")
        self.assertEqual(set(events[1:]), set(map(str, self.bundles())))

    def test_worker_detects_missing_runner_data(self):
        script, env = self.worker_fixture()
        result = subprocess.run(["bash", str(script), "beta"], env=env,
                                text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("No preserved symbols", result.stderr)

    def test_auxiliary_jobs_run_after_failure_without_symbols_artifacts(self):
        config = (BUILDBOX.parent / ".gitlab-ci.yml").read_text()
        self.assertNotIn(".ci-symbols/", config)
        for job in ("dictator", ".symbols"):
            body = re.search(r"^" + re.escape(job) + r":\n((?:[ \t].*\n|\n)*)", config, re.MULTILINE).group(1)
            self.assertIn("    when: always\n", body)
            self.assertIn("    resource_group: telegram-mac-build\n", body)
            self.assertIn("    dependencies: []\n", body)


    def test_skip_apps_telegram_leaves_a_marker_the_symbols_job_accepts(self):
        with tempfile.TemporaryDirectory() as root:
            env = dict(os.environ, SKIP_APPS="dictator, telegram", TELEGRAM_SYMBOLS_ROOT=root, TELEGRAM_BUILD_ROOT=root,
                       CI_PROJECT_ID="5", CI_PIPELINE_ID="6")
            env.pop("SHIP_GATE", None)
            built = subprocess.run(["bash", str(BUILDBOX / "internal.sh"), "Stable"], env=env, cwd=BUILDBOX.parent,
                                   text=True, capture_output=True)
            self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
            self.assertTrue(Path(root, "5", "6", "stable.skipped").is_file())
            symbols = subprocess.run(["bash", str(BUILDBOX / "symbols.sh"), "stable"], env=env,
                                     text=True, capture_output=True)
            self.assertEqual(symbols.returncode, 0, symbols.stdout + symbols.stderr)
            self.assertIn("wasn't built in this pipeline", symbols.stdout)


if __name__ == "__main__":
    unittest.main()
