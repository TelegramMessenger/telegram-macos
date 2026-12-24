import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_tests


class RunTests(unittest.TestCase):
    def test_the_list_and_the_log_name_tests_alike(self):
        self.assertEqual(run_tests.listed("Building\nApp.One/testA\nApp.One/testB\n"), ["App.One/testA", "App.One/testB"])
        log = "SQL errorTest Case '-[App.One testA]' passed (0.250 seconds).\nTest Case '-[App.One testB]' started.\n"
        self.assertEqual(run_tests.results(log), [("App.One/testA", "passed", 0.25)])

    def test_every_class_lands_in_one_shard_by_its_time(self):
        tests = ["App.Slow/testA", "App.One/testA", "App.Two/testA", "App.Three/testA"]
        shards = run_tests.balance(tests, {"App.Slow/testA": 9, "App.One/testA": 3, "App.Two/testA": 3, "App.Three/testA": 3}, 2)
        self.assertEqual([sorted(shard) for shard in shards], [["App.Slow"], ["App.One", "App.Three", "App.Two"]])

    def test_a_crash_a_failure_and_a_missing_test_are_told(self):
        expected = ["App.One/testA", "App.One/testB"]
        self.assertEqual(run_tests.problems(expected, [("process 0", 0)], [(name, "passed", 1) for name in expected]), [])
        self.assertEqual(run_tests.problems(expected, [("process 0", -5)], [("App.One/testA", "failed", 1)]),
                         ["process 0 exited with -5", "App.One/testA failed", "App.One/testB did not finish", "1 tests ran, 2 are listed"])
        twice = run_tests.problems(expected, [], [("App.One/testA", "passed", 1), ("App.One/testA", "passed", 1), ("App.One/testB", "passed", 1)])
        self.assertEqual(twice, ["App.One/testA ran 2 times", "3 tests ran, 2 are listed"])


if __name__ == "__main__":
    unittest.main()
