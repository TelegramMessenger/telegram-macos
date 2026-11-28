import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import unittest

from build import declaration


ROOT = Path(__file__).resolve().parents[3]
CHANNEL = "beta-sparkle2-test"


class FeedChannelTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.plist = self.root / "Host.app/Contents/Info.plist"
        self.plist.parent.mkdir(parents=True)
        self.original = (ROOT / "Telegram-Mac/Info.plist").read_bytes()
        self.plist.write_bytes(self.original)

    def configure(self, channel=None):
        env = dict(os.environ)
        env.pop("TELEGRAM_FEED_CHANNEL", None)
        if channel is not None:
            env["TELEGRAM_FEED_CHANNEL"] = channel
        return subprocess.run(["python3", str(ROOT / "buildbox/configure-update-feed.py"), str(self.plist)], env=env, capture_output=True, text=True)

    def test_default_and_empty_leave_plist_byte_identical(self):
        for channel in (None, ""):
            result = self.configure(channel)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(self.plist.read_bytes(), self.original)

    def test_override_changes_only_feed_and_transport(self):
        result = self.configure(CHANNEL)
        self.assertEqual(result.returncode, 0, result.stderr)
        expected = plistlib.loads(self.original)
        expected.update(SUFeedURL=f"https://mac-updates.telegram.org/{CHANNEL}/versions.xml", TelegramDisableUpdateChannel=True)
        self.assertEqual(plistlib.loads(self.plist.read_bytes()), expected)

    def test_reserved_and_unsafe_channels_fail_without_editing(self):
        for channel in ("beta", "updates", "stable", "../beta", "x/y", "x;id", "x y", "-bad", "UPPER"):
            with self.subTest(channel=channel):
                self.assertNotEqual(self.configure(channel).returncode, 0)
                self.assertEqual(self.plist.read_bytes(), self.original)

    def test_build_configures_synced_source_before_archiving(self):
        source = (ROOT / "buildbox/build-mac.sh").read_text()
        invocation = 'python3 "$PWDPATH/buildbox/configure-update-feed.py" Telegram-Mac/Info.plist'
        self.assertIn(invocation, source)
        self.assertLess(source.index("sync-source.sh"), source.index(invocation))
        self.assertLess(source.index(invocation), source.index("archive-release.sh"))

    def test_runtime_driver_and_fallback_use_built_plist(self):
        source = (ROOT / "Telegram-Mac/updater/AppUpdateViewController.swift").read_text()
        pieces = [declaration(source, pattern) for pattern in (
            r"^private var updateChannelEnabled:", r"^private func makeUpdateDriver\(",
            r"^private func alternateUpdaterSource\(", r"^func setAppUpdaterBaseDomain\(")]
        main = self.root / "main.swift"
        main.write_text('''import Foundation
class AccountContext {}
enum UpdaterSource { case external(context: AccountContext?); case `internal`(context: AccountContext) }
class TelegramUpdater { var domain: String?; var host: String? }
let updater = TelegramUpdater()
class ExternalUpdateDriver { init(updater: TelegramUpdater) {} }
class InternalUpdateDriver: ExternalUpdateDriver {
    init(updater: TelegramUpdater, context: AccountContext) { super.init(updater: updater) }
}
let feedBundle = Bundle(path: CommandLine.arguments[1])!
''' + "\n".join(pieces).replace("Bundle.main", "feedBundle") + '''
let context = AccountContext()
print(makeUpdateDriver(.internal(context: context)) is InternalUpdateDriver)
print(alternateUpdaterSource(.external(context: context)) != nil)
print(alternateUpdaterSource(.internal(context: context)) != nil)
setAppUpdaterBaseDomain("https://alternate.invalid")
print(updater.host ?? "none")
''')
        executable = self.root / "transport"
        compiled = subprocess.run(["xcrun", "swiftc", "-D", "BETA", "-module-cache-path", str(self.root / "modules"), str(main), "-o", str(executable)], capture_output=True, text=True)
        self.assertEqual(compiled.returncode, 0, compiled.stderr)
        for channel, expected in ((None, ["true", "true", "true", "alternate.invalid"]), (CHANNEL, ["false", "false", "false", "none"])):
            self.assertEqual(self.configure(channel).returncode, 0)
            result = subprocess.run([str(executable), str(self.plist.parents[1])], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.splitlines(), expected)

    def test_ci_job_is_isolated_and_mirrors_beta(self):
        text = (ROOT / ".gitlab-ci.yml").read_text()
        blocks = dict(re.findall(r"(?m)^([\w.-]+):\n((?:[ \t].*\n|\n)+)", text))
        self.assertIn("sparkle2-test", blocks)
        job = blocks["sparkle2-test"]
        self.assertIn('TELEGRAM_FEED_CHANNEL: beta-sparkle2-test', job)
        self.assertIn('TELEGRAM_DEPLOY_BRANCH: sparkle2-port', job)
        self.assertIn('TELEGRAM_DEPLOY_DIR: "$CI_PROJECT_DIR/../deploy-sparkle2-test"', job)
        normalized = re.sub(r"    variables:\n(?:        .*\n)+", "", job).replace("sparkle2-test", "beta")
        self.assertEqual(normalized.strip(), blocks["beta"].strip())
        for name, block in blocks.items():
            if name != "sparkle2-test":
                self.assertNotIn("sparkle2-test", block)

    def test_toolbox_override_and_default_select_their_own_branches(self):
        project = self.root / "app"
        project.mkdir()
        (self.root / "deploy").mkdir()
        private_deploy = self.root / "deploy-sparkle2-test"
        private_deploy.mkdir()
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        (bin_dir / "variables.sh").write_text('deploy_repository=fixture\n')
        git = bin_dir / "git"
        git.write_text('#!/bin/sh\nprintf "%s\\n" "$*" >> "$GIT_LOG"\nprintf "%s\\n" "$PWD" >> "$GIT_LOG.cwd"\n')
        git.chmod(0o755)
        for branch in ("", "sparkle2-port"):
            log = self.root / (branch or "default")
            env = dict(os.environ, PATH=str(bin_dir) + os.pathsep + os.environ["PATH"], GIT_LOG=str(log), TELEGRAM_DEPLOY_BRANCH=branch)
            if branch:
                env["TELEGRAM_DEPLOY_DIR"] = str(private_deploy)
            result = subprocess.run(["bash", str(ROOT / "buildbox/sync-toolbox.sh")], cwd=project, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            calls = log.read_text().splitlines()
            if branch:
                self.assertIn("fetch origin sparkle2-port", calls)
                self.assertIn("checkout --detach FETCH_HEAD", calls)
                self.assertNotIn("pull origin master", calls)
                self.assertEqual(set(Path(str(log) + ".cwd").read_text().splitlines()), {str(private_deploy)})
            else:
                self.assertEqual(calls, ["reset --hard", "pull origin master"])

    def test_internal_uses_selected_deploy_and_keeps_private_symbols_out_of_beta(self):
        source = (ROOT / "buildbox/internal.sh").read_text()
        self.assertIn('DEPLOY_DIR="${TELEGRAM_DEPLOY_DIR:-$PWD/../deploy}"', source)
        self.assertIn('export PATH="$PATH:$DEPLOY_DIR"', source)
        self.assertIn('Telegram-Mac/Info.plist "$DEPLOY_DIR"', source)
        self.assertIn('[ -z "${TELEGRAM_FEED_CHANNEL:-}" ]', source.split('preserve-symbols.sh prepare')[0].splitlines()[-2])

    def test_private_deploy_helpers_take_precedence_over_runner_path(self):
        source = (ROOT / "buildbox/internal.sh").read_text().split('tag="$1"')[0]
        normal = self.root / "normal-deploy"
        private = self.root / "private-deploy"
        for directory in (normal, private):
            directory.mkdir()
            helper = directory / "deploy-Beta.sh"
            helper.write_text("#!/bin/sh\nexit 0\n")
            helper.chmod(0o755)
        env = dict(os.environ, PATH=str(normal) + os.pathsep + os.environ["PATH"], TELEGRAM_FEED_CHANNEL=CHANNEL, TELEGRAM_DEPLOY_DIR=str(private))
        result = subprocess.run(["bash", "-c", source + '\ncommand -v deploy-Beta.sh\n'], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(Path(result.stdout.strip()).resolve(), (private / "deploy-Beta.sh").resolve())


if __name__ == "__main__":
    unittest.main()
