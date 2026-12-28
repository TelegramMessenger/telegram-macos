import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/xcode27.sh"
PLAIN = '\t\t%024X /* Debug */ = {\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {\n\t\t\t\tMACOSX_DEPLOYMENT_TARGET = %s;\n\t\t\t};\n\t\t\tname = Debug;\n\t\t};\n'
QUOTED = '\t\t%024X = {\n\t\t\t"isa" = "XCBuildConfiguration";\n\t\t\t"buildSettings" = {\n\t\t\t"MACOSX_DEPLOYMENT_TARGET" = %s;\n\t\t};\n\t\t\t"name" = "Debug";\n\t\t};\n'
CORE = 'swiftSettings: [\n    .unsafeFlags(["-warnings-as-errors"]),\n    .define("TELEGRAM_AGENT_API"),\n]\n'
SHADERS = 'path: "Sources",\n    exclude: ["Mac"],\n    resources: [.copy("Shaders.metal")],\n    plugins: [])\n'


@unittest.skipUnless(sys.platform == "darwin", "xcode27.sh uses the macOS sed")
class Xcode27Tests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="xcode 27 "))
        self.addCleanup(shutil.rmtree, self.root)
        text = SCRIPT.read_text()
        self.projects = re.search(r"PROJECTS=\(\n(.*?)\n\)", text, re.S)[1].split()
        manifests = re.search(r"SHADER_MANIFESTS=\(\n(.*?)\n\)", text, re.S)[1].split()
        core = re.search(r"TELEGRAM_CORE_MANIFEST=(\S+)", text)[1]
        self.paths = [*self.projects, core, *manifests]
        self.write("scripts/xcode27.sh", text)
        for path in self.projects:
            self.write(path, "MACOSX_DEPLOYMENT_TARGET = 10.13\n" if path.endswith(".xcconfig")
                       else PLAIN % (1, "10.12") + PLAIN % (2, "12.3") + QUOTED % (3, '"10.13"') + PLAIN % (4, "11.0"))
        self.write(core, CORE)
        for path in manifests:
            self.write(path, SHADERS)
        for command in (["init", "-q"], ["add", "-A"], ["commit", "-qm", "base"]):
            self.git(*command)

    def write(self, path, text):
        (self.root / path).parent.mkdir(parents=True, exist_ok=True)
        (self.root / path).write_text(text)

    def git(self, *arguments):
        environment = {**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null"}
        command = ["git", "-c", "user.name=test", "-c", "user.email=test@localhost", *arguments]
        return subprocess.run(command, cwd=self.root, env=environment, check=True, capture_output=True, text=True).stdout

    def run_script(self, action):
        return subprocess.run(["bash", "scripts/xcode27.sh", action], cwd=self.root, check=True, capture_output=True, text=True).stdout.splitlines()

    def targets(self, path):
        return re.findall(r'MACOSX_DEPLOYMENT_TARGET"? = ([^;\n]+)', (self.root / path).read_text())

    def test_apply_raises_every_spelling_of_the_target(self):
        self.run_script("apply")
        for path in self.projects:
            expected = ["12.0"] if path.endswith(".xcconfig") else ["12.0", "12.3", "12.0", "12.0"]
            self.assertEqual(self.targets(path), expected, path)

    def test_revert_restores_the_files_and_keeps_other_edits(self):
        self.run_script("apply")
        self.run_script("apply")
        self.run_script("revert")
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.run_script("apply")
        edited = self.root / self.projects[0]
        edited.write_text(edited.read_text() + "// kept\n")
        self.run_script("revert")
        self.assertEqual(self.git("diff", "--numstat").split("\t")[:2], ["1", "0"])

    def test_revert_uses_the_nested_checkout_head_and_keeps_local_edits(self):
        sparkle = self.root / "submodules/Sparkle"
        config = sparkle / "Configurations/ConfigCommon.xcconfig"
        config.write_text("MACOSX_DEPLOYMENT_TARGET = 10.11\n")
        for command in (["init", "-q"], ["add", "."], ["commit", "-qm", "nested"]):
            self.git("-C", sparkle, *command)
        self.run_script("apply")
        config.write_text(config.read_text() + "OTHER_SETTING = YES\n")
        self.run_script("revert")
        self.assertEqual(config.read_text(), "MACOSX_DEPLOYMENT_TARGET = 10.11\nOTHER_SETTING = YES\n")

    def test_revert_reports_a_file_missing_from_head_and_leaves_it_alone(self):
        path = self.projects[0]
        self.git("rm", "--cached", path)
        self.git("commit", "-qm", "untrack project")
        self.run_script("apply")
        before = (self.root / path).read_bytes()
        result = subprocess.run(["bash", "scripts/xcode27.sh", "revert"], cwd=self.root, capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn("not in HEAD: " + path, result.stderr)
        self.assertEqual((self.root / path).read_bytes(), before)

    def test_repeated_apply_and_revert_do_not_rewrite_unchanged_files(self):
        def snapshot(path):
            info = path.stat()
            return path.read_bytes(), info.st_mode, info.st_ino, info.st_mtime_ns, info.st_ctime_ns, path.parent.stat().st_mtime_ns

        for action in ("apply", "revert"):
            with self.subTest(action=action):
                original = {name: (self.root / name).read_bytes() for name in self.paths}
                changed = self.run_script(action)
                for name in self.paths:
                    self.assertIn("changed:   " + name, changed)
                    self.assertNotEqual(original[name], (self.root / name).read_bytes(), name)
                before = {name: snapshot(self.root / name) for name in self.paths}
                unchanged = self.run_script(action)
                for name in self.paths:
                    self.assertIn("unchanged: " + name, unchanged)
                    self.assertEqual(before[name], snapshot(self.root / name), name)
        self.assertEqual(self.git("status", "--porcelain"), "")

    def test_linked_project_and_missing_project_are_reported_without_touching_the_target(self):
        linked, missing = self.projects[:2]
        target = self.root / "other.pbxproj"
        (self.root / linked).rename(target)
        (self.root / linked).symlink_to(target)
        (self.root / missing).unlink()
        before = target.read_bytes()
        result = subprocess.run(["bash", "scripts/xcode27.sh", "apply"], cwd=self.root, capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn("linked: " + linked, result.stderr)
        self.assertIn("missing: " + missing, result.stderr)
        self.assertTrue((self.root / linked).is_symlink())
        self.assertEqual(before, target.read_bytes())

    def test_every_listed_file_sets_a_target(self):
        for path in self.projects:
            if (ROOT / path).exists():
                self.assertTrue("MACOSX_DEPLOYMENT_TARGET" in (ROOT / path).read_text(), path)


if __name__ == "__main__":
    unittest.main()
