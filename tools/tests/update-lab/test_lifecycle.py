import os
from pathlib import Path
import plistlib
import subprocess

from build import ROOT, UPDATER, extract, framework_path
from test_signing import SigningFixture


class LifecycleTests(SigningFixture):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        directory = Path(cls.build.name)
        framework = framework_path()
        main = directory / "main.swift"
        main.write_text(extract(Path(os.environ.get("UPDATE_LAB_SOURCE", ROOT / UPDATER)).read_text()) + "\n" + Path(__file__).with_name("LifecycleMain.swift").read_text())
        cls.binary = directory / "lifecycle"
        result = subprocess.run(["xcrun", "swiftc", "-D", "DEBUG", "-O", "-module-cache-path", str(directory / "modules"), "-F", str(framework.parent), "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", str(framework.parent), str(Path(__file__).with_name("Stubs.swift")), str(main), "-o", str(cls.binary)], capture_output=True, text=True)
        if result.returncode:
            raise AssertionError(result.stdout + result.stderr)

    def invoke(self, mode):
        host = self.directory / "Host.app/Contents"
        host.mkdir(parents=True)
        (host / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "org.telegram.lifecycle." + self.directory.name, "CFBundleVersion": "100", "CFBundleExecutable": "Host", "SUPublicEDKey": self.public, "SUFeedURL": "https://example.invalid/feed.xml"}))
        self.feed.write_bytes(b'<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><enclosure url="https://update-lab.invalid/missing.zip" sparkle:version="102" length="10"/></item></channel></rss>')
        self.run_tool("sign-feed", self.feed, self.key)
        result = subprocess.run([str(self.binary), mode, str(host.parent), str(self.feed)], env=dict(os.environ, CFFIXED_USER_HOME=str(self.directory)), capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_newer_stage_failure_keeps_ready_install_reply(self):
        self.invoke("stage")

    def test_quit_from_main_queue_completes_asynchronously(self):
        self.invoke("async-quit")

    def test_recovered_archive_failure_installs_on_quit(self):
        self.invoke("fallback-quit")

    def test_quit_does_not_veto_installation(self):
        self.invoke("quit")

    def test_previous_installer_error_cannot_abort_current_attempt(self):
        self.invoke("stale")
