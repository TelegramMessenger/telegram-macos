from pathlib import Path
import subprocess
import tempfile
import unittest

from build import ROOT, framework_path


class InstallerSessionsTests(unittest.TestCase):
    def test_ready_staged_and_retry_sessions_have_independent_services_and_relaunch_choices(self):
        with tempfile.TemporaryDirectory(prefix="installer-session-tests-") as temporary:
            binary = Path(temporary) / "sessions"
            framework = framework_path()
            subprocess.run(["xcrun", "clang", "-fobjc-arc", "-I", str(ROOT / "buildbox/sparkle2"), "-F", str(framework.parent), "-framework", "Sparkle", "-framework", "Foundation", "-Wl,-rpath," + str(framework.parent), str(Path(__file__).with_name("SessionsTests.m")), "-o", str(binary)], check=True, capture_output=True)
            subprocess.run([str(binary)], check=True, capture_output=True)
