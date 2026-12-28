import importlib.machinery
import importlib.util
import shlex
import unittest
from pathlib import Path
from unittest.mock import patch

TOOL = Path(__file__).resolve().parents[1] / "tgprecommit"
loader = importlib.machinery.SourceFileLoader("tgprecommit_tool", str(TOOL))
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)


class TgprecommitRegressionTests(unittest.TestCase):
    def test_added_lines_counts_context_in_combined_hunks(self):
        diff = "@@ -1 +1,3 @@\n+a\n x\n+b\n"
        with patch.object(mod, "git", side_effect=["", "x.swift", diff]):
            change = mod.Change("staged", None, [])
            self.assertEqual(change.added_lines("x.swift"), [(1, "a"), (3, "b")])

    def test_tgtest_command_preserves_quoted_package_path(self):
        command = 'swift test --package-path "packages/A B" --filter ATests'
        result = mod.tgtest_command(command)
        self.assertEqual(result[1:], ["--package", "packages/A B", "ATests"])

    def test_run_tests_quotes_testcache_path_with_spaces(self):
        command = '../loom-ui-refactoring/tools/testcache.sh "$PWD" -- --filter "ATests"'
        with patch.object(mod, "coordination_tool", return_value="/a b/testcache.sh"), \
                patch.object(mod, "run_tool") as run:
            mod.run_tests([command], None)
            arguments = run.call_args.args[1]
            self.assertEqual(shlex.split(arguments[-1])[0], "/a b/testcache.sh")


if __name__ == "__main__":
    unittest.main()
