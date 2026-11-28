import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest

from build import ROOT


class LocalAgentTests(unittest.TestCase):
    def test_process_monitor_keeps_ready_targets_alive_and_replies_once(self):
        with tempfile.TemporaryDirectory(prefix="installer-agent-tests-") as temporary:
            binary = Path(temporary) / "agent-tests"
            source = ROOT / "buildbox/sparkle2/LocalInstallerAgent.m"
            self.assertTrue(source.is_file(), "User-level preparation must not launch a resident progress app")
            result = subprocess.run(["xcrun", "clang", "-fobjc-arc", "-framework", "Foundation", "-framework", "ApplicationServices", "-I", str(ROOT / "buildbox/sparkle2"), "-I", str(ROOT / "submodules/Sparkle/Sparkle/InstallerProgress"), str(source), str(Path(__file__).with_name("LocalAgentTests.m")), "-o", str(binary)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            result = subprocess.run([str(binary), temporary], capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_only_privileged_installations_launch_the_progress_app(self):
        spec = importlib.util.spec_from_file_location("adapter", ROOT / "buildbox/sparkle2/prepare.py")
        adapter = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(adapter)
        with tempfile.TemporaryDirectory() as temporary:
            adapter.prepare(Path(temporary))
            source = (Path(temporary) / "SUInstallerLauncher.m").read_text()
            self.assertIn("if (!(inSystemDomain || rootUser))", source)
            self.assertIn("@(systemDomain || rootUser).stringValue", source)
            self.assertIn("TGLocalInstallerAgent", (Path(temporary) / "AgentConnection.m").read_text())


if __name__ == "__main__":
    unittest.main()
