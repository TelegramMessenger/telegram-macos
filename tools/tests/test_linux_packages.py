import contextlib
import importlib.machinery
import importlib.util
import io
import json
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
loader = importlib.machinery.SourceFileLoader("test_linux_packages_tool", str(TOOLS / "test-linux-packages"))
spec = importlib.util.spec_from_loader(loader.name, loader)
tool = importlib.util.module_from_spec(spec)
loader.exec_module(tool)

SWIFT = """#!/bin/sh
[ "$1" = swift ] && shift
[ "$1" = --version ] && echo "Swift version 1" && exit 0
echo "$@" >> "$(dirname "$0")/calls"
case "$3" in
*/Broken) exit 1;;
*/Crashing) [ -e "$0.crashed" ] || { touch "$0.crashed"; exit 139; };;
esac
"""

WIN_SWIFT = """import sys
from pathlib import Path
args = sys.argv[1:]
if args and args[0] == "swift":
    args = args[1:]
if args and args[0] == "--version":
    print("Swift version 1")
    sys.exit(0)
here = Path(__file__).resolve().parent
with open(here / "calls", "a", encoding="utf-8") as handle:
    handle.write(" ".join(args) + "\\n")
target = Path(args[2]).name if len(args) > 2 else ""
if target == "Broken":
    sys.exit(1)
if target == "Crashing":
    flag = Path(__file__).with_suffix(".crashed")
    if not flag.exists():
        flag.touch()
        sys.exit(139)
"""


class ScriptTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="пакеты-")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        for name in ["First", "Second", "Broken", "Crashing"]:
            (self.root / "packages" / name).mkdir(parents=True)
            (self.root / "packages" / name / "Package.swift").touch()
        (self.root / "tools").mkdir()
        if sys.platform == "win32":
            self.swift = self.root / "container.py"
            self.swift.write_text(WIN_SWIFT, encoding="utf-8")
            self.prefix = f'"{Path(sys.executable).as_posix()}" "{self.swift.as_posix()}"'
        else:
            self.swift = self.root / "container"
            self.swift.write_text(SWIFT)
            self.swift.chmod(0o755)
            self.prefix = str(self.swift)
        self.record("First", "Second")
        for patch in [mock.patch.object(tool, "ROOT", self.root), mock.patch.object(tool.os, "environ", tool.os.environ.copy())]:
            patch.start()
            self.addCleanup(patch.stop)
        tool.os.environ.pop("GITHUB_STEP_SUMMARY", None)
        tool.os.environ.pop("TELEGRAM_ENGINE", None)

    def record(self, *names, engine=(), only={}):
        (self.root / tool.LIST).write_text(json.dumps({"packages": names, "engine": engine, "only": only, "blocked": {"Camera": "needs a camera"}}))

    def test_a_missing_toolchain_is_named_without_a_traceback(self):
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors), self.assertRaises(SystemExit) as raised:
            tool.main(["--prefix", "no-such-toolchain-runner"])
        self.assertEqual(raised.exception.code, 2)
        self.assertIn("cannot run no-such-toolchain-runner swift --version", errors.getvalue())

    def run_tool(self, *arguments):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = tool.main(["--prefix", self.prefix, *arguments])
        return code, output.getvalue()

    def git(self, *arguments):
        subprocess.run(["git", "-C", str(self.root), "-c", "user.name=t", "-c", "user.email=", *arguments], check=True, stdout=subprocess.DEVNULL)

    def test_builds_every_listed_package_through_the_prefix(self):
        code, output = self.run_tool()
        self.assertEqual(code, 0)
        calls = (self.root / "calls").read_text(encoding="utf-8").splitlines()
        self.assertEqual([call.split(" --scratch-path")[0] for call in calls], [f"build --package-path {self.root / 'packages' / name}" for name in ["First", "Second"]])
        self.assertIn("2 of 2 packages build whole.", output)
        self.assertIn("- Camera: needs a camera", output)

    def test_packages_of_the_engine_are_built_only_with_it(self):
        self.record("First", engine=["Second"])
        self.assertRegex(self.run_tool()[1], r"1 of 1 packages(.|\n)*Not built without TELEGRAM_ENGINE.*\n\n- Second")
        tool.os.environ["TELEGRAM_ENGINE"] = "/engine"
        output = self.run_tool()[1]
        self.assertRegex(output, r"\| First .*\n\| Second .*")
        self.assertNotIn("Not built without", output)

    def test_a_part_that_is_left_out_is_named(self):
        listed = {"packages": ["First", "Second"], "engine": [], "blocked": {}, "partial": {"Second": {"needs": "libraries/*/film.h", "skips": "its helper needs the film library"}}}
        (self.root / tool.LIST).write_text(json.dumps(listed))
        code, output = self.run_tool()
        self.assertEqual(code, 0)
        self.assertIn("SKIPPED in Second: its helper needs the film library\n", output)
        self.assertRegex(output, r"\| Second \| \d+ \| built in part, the rest SKIPPED \|(.|\n)*1 of 2 packages build whole.")
        (self.root / "libraries/x64").mkdir(parents=True)
        (self.root / "libraries/x64/film.h").touch()
        output = self.run_tool()[1]
        self.assertNotIn("SKIPPED", output)
        self.assertIn("2 of 2 packages build whole.", output)

    def test_a_package_of_one_system_is_built_only_there(self):
        self.record("Broken", "First", engine=["Second"], only={"Broken": "linux", "Second": "windows"})
        tool.os.environ["TELEGRAM_ENGINE"] = "/engine"
        for platform, result, built, skipped in [("linux", 1, "First", "Second"), ("windows", 0, "Second", "Broken")]:
            with mock.patch.object(tool, "PLATFORM", platform):
                code, output = self.run_tool()
                self.assertEqual(code, result)
                self.assertRegex(output, rf"\| {built} \| \d+ \| built \|")
                self.assertNotIn(f"Building {skipped}", output)
                self.assertRegex(output, rf"Not made for {platform.capitalize()}, not built:\n\n- {skipped}\n")
                self.assertEqual(self.run_tool("First")[0], 0)

    def test_a_failure_doesnt_hide_the_packages_after_it(self):
        self.record("Broken", "First")
        code, output = self.run_tool()
        self.assertEqual(code, 1)
        self.assertRegex(output, r"\| Broken \| \d+ \| failed \|\n\| First \| \d+ \| built \|")
        self.assertIn("Failed: Broken.", output)

    def test_only_a_crash_of_the_toolchain_is_tried_again(self):
        self.record("Crashing", "Broken")
        code, output = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn("crashed with exit code 139; building Crashing once more", output)
        self.assertIn("Failed: Broken.", output)
        self.assertEqual(len((self.root / "calls").read_text(encoding="utf-8").splitlines()), 3)

    def test_a_named_package_can_be_tried_before_it_is_listed(self):
        self.assertEqual(self.run_tool("Broken")[0], 1)
        with self.assertRaises(SystemExit), contextlib.redirect_stderr(io.StringIO()):
            self.run_tool("Missing")

    def test_the_list_only_grows(self):
        (self.root / tool.LIST).unlink()
        self.git("init", "-q")
        self.git("commit", "-q", "--allow-empty", "-m", "before the list")
        self.record("First", engine=["Second"])
        self.assertEqual(self.run_tool("--base", "HEAD")[0], 0)
        self.git("add", tool.LIST)
        self.git("commit", "-q", "-m", "list")
        self.record("First", "Second", "Broken")
        self.assertEqual(tool.removed(tool.recorded("HEAD"), ["First", "Second", "Broken"]), [])
        self.record("First")
        code, output = self.run_tool("--base", "HEAD")
        self.assertEqual(code, 1)
        self.assertIn("lost Second", output)
        (self.root / "packages/Second/Package.swift").unlink()
        self.assertEqual(self.run_tool("--base", "HEAD")[0], 0)
        with self.assertRaisesRegex(SystemExit, "not a commit"):
            self.run_tool("--base", "missing")


class ListTests(unittest.TestCase):
    def test_listed_packages_exist_and_ci_runs_for_each(self):
        listed = json.loads((tool.ROOT / tool.LIST).read_text(encoding="utf-8"))
        names = listed["packages"]
        self.assertGreaterEqual(len(names), 15)
        self.assertEqual(names, sorted(set(names), key=str.lower))
        self.assertEqual(listed["engine"], sorted(listed["engine"], key=str.lower))
        self.assertLessEqual(set(listed["only"]), set(tool.whole(listed)))
        self.assertLessEqual(set(listed["only"].values()), {"linux", "windows"})
        every = [*tool.whole(listed), *listed["blocked"]]
        self.assertEqual(len(every), len(set(every)))
        for name in every:
            self.assertTrue((tool.ROOT / "packages" / name / "Package.swift").is_file(), name)
        for workflow_path in [".github/workflows/isolated-parsers-linux.yml", ".github/workflows/isolated-parsers-windows.yml"]:
            workflow = (tool.ROOT / workflow_path).read_text(encoding="utf-8")
            if re.search(r"^\s+pull_request:", workflow, re.M):
                self.assertEqual(set(names) - set(re.findall(r"- 'packages/([^/*]+)/\*\*'", workflow)), set(), workflow_path)
                for path in ["tools/test-linux-packages", tool.LIST]:
                    self.assertIn(f"- '{path}'\n", workflow, workflow_path)
            else:
                self.assertRegex(workflow, re.compile(r"^\s+workflow_dispatch:", re.M), workflow_path)


if __name__ == "__main__":
    unittest.main()
