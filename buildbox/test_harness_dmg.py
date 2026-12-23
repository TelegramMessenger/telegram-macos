import os
from pathlib import Path
import subprocess
import tempfile
import time
import unittest


BUILDBOX = Path(__file__).resolve().parent
QUIET = ":\n"
REMOTE = """record="$STUB_DIR/$(basename "$0").calls"
printf '%s\\n' "$*" >> "$record"
count=$(wc -l < "$record" | tr -d ' ')
mode="${REMOTE_MODE:-}"
case "$mode" in
    down) echo "ssh: connect to host updates port 22: Operation timed out" >&2; exit 255 ;;
    flaky) [ "$count" -ge 2 ] || exit 255 ;;
esac
if [ "$(basename "$0")" = scp ]; then
    for target in "$@"; do :; done
    cp "${@: -2:1}" "$STUB_DIR/server/${target##*/}"
    exit 0
fi
for command in "$@"; do :; done
HOME="$STUB_DIR" /bin/sh -c "$command"
status=$?
if [ "$mode" = drop ] && [ "$count" = 1 ]; then exit 255; fi
exit "$status"
"""


class HarnessDmgUploadTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.bin = self.root / "bin"
        self.server = self.root / "server"
        self.server.mkdir()
        (self.root / "beta").symlink_to(self.server)
        for name, body in {
            "xcrun": QUIET,
            "ditto": 'mkdir -p "$2"\n',
            "hdiutil": 'if [ "$1" = create ]; then for last in "$@"; do :; done; printf dmg > "$last"; fi\n',
            "codesign": QUIET,
            "spctl": QUIET,
            "ssh": REMOTE,
            "scp": REMOTE,
        }.items():
            self.write_script(self.bin / name, body)
        self.notary = self.root / "notarize.py"
        self.notary.write_text("")
        self.app = self.root / "Dictator.app"
        self.app.mkdir()
        self.out = self.root / "out"
        self.out.mkdir()

    def write_script(self, path, body):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("#!/bin/bash\nset -uo pipefail\n" + body)
        path.chmod(0o755)

    def publish(self, mode, **extra):
        env = dict(os.environ, **extra, PATH=str(self.bin) + os.pathsep + os.environ["PATH"], STUB_DIR=str(self.root), REMOTE_MODE=mode,
                   HARNESS_NOTARIZE=str(self.notary), HARNESS_REMOTE_RETRY_DELAY="0", ssh_address="lab@updates:", ssh_host="lab@updates", beta_env="beta")
        started = time.monotonic()
        result = subprocess.run(["bash", str(BUILDBOX / "harness-dmg.sh"), str(self.app), "1.2.3", str(self.out), "Developer ID"], env=env, capture_output=True, text=True, timeout=60)
        return result, time.monotonic() - started

    def calls(self, tool):
        path = self.root / (tool + ".calls")
        return path.read_text().splitlines() if path.exists() else []

    def test_an_unreachable_host_gets_three_bounded_attempts_and_a_clear_error(self):
        result, elapsed = self.publish("down")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(len(self.calls("scp")), 3)
        self.assertEqual(self.calls("ssh"), [])
        self.assertIn("error: scp to the update host failed 3 times (last status 255), giving up; Dictator 1.2.3 is not published", result.stderr)
        self.assertLess(elapsed, 30)
        for call in self.calls("scp"):
            self.assertTrue(call.startswith("-o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 "), call)

    def test_a_flaky_connection_still_publishes_once(self):
        result, _ = self.publish("flaky")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(self.calls("scp")), 2)
        self.assertEqual(os.readlink(self.server / "Dictator.dmg"), "Dictator-1.2.3.dmg")
        self.assertEqual(sorted(path.name for path in self.server.iterdir()), ["Dictator-1.2.3.dmg", "Dictator.dmg"])

    def test_a_reply_lost_after_the_move_finishes_the_same_publication(self):
        result, _ = self.publish("drop")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(self.calls("ssh")), 2)
        self.assertEqual(os.readlink(self.server / "Dictator.dmg"), "Dictator-1.2.3.dmg")
        self.assertEqual(sorted(path.name for path in self.server.iterdir()), ["Dictator-1.2.3.dmg", "Dictator.dmg"])


    def test_a_signature_that_waits_for_a_locked_keychain_fails_instead_of_hanging(self):
        self.write_script(self.bin / "codesign", 'if [ "$1" = --force ]; then sleep 30; fi\n')
        result, elapsed = self.publish("", HARNESS_DMG_SIGN_TIMEOUT="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("error: signing Dictator-1.2.3.dmg failed or took over 1 s", result.stderr)
        self.assertEqual(self.calls("scp"), [])
        self.assertLess(elapsed, 15)


if __name__ == "__main__":
    unittest.main()
