import json
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest

import launcher
import measure


def traverse(rate):
    args = SimpleNamespace(app=None, action="measure", count=300, only=[], without=[], hard=False, night=False, channel=False)
    with launcher.session(args, int(rate)):
        measure.fling(settle=5000, mode="stress-rest")
        run = {}
        for direction in ("up", "down"):
            ids = set()
            for attempt in range(20):
                samples = measure.fling(direction, velocity=40000, finger=210, settle=290)["samples"]
                ids.update(n for sample in samples for n in measure.visible_ids(sample[8]))
                reached = measure.endpoint(samples, direction, args.count)
                if reached:
                    break
            run[direction] = dict(endpoint_seen=reached, min_id=min(ids), max_id=max(ids))
            print(rate, direction, attempt + 1, run[direction], flush=True)
        return run


class UpdatingHistory(unittest.TestCase):
    def check_run(self, run):
        self.assertTrue(run["up"]["endpoint_seen"], f"Stopped at #{run['up']['min_id']}")
        first = run["up"]["min_id"]
        self.assertTrue(first is not None and first <= 1,
                        f"Oldest endpoint reported without reaching #1 (minimum #{first})")
        self.assertTrue(run["down"]["endpoint_seen"], "Did not return to the live edge")
        self.assertGreater(run["down"]["max_id"] or 0, 300, "Never saw an arrival")

    def test_arrivals_keep_both_ends_reachable(self):
        for rate in ("10", "100"):
            with self.subTest(rate=rate):
                if self.live:
                    self.check_run(traverse(rate))
                    continue
                self.assertIn(rate, self.runs, f"No measurement for rate {rate}")
                for path, run in self.runs[rate]:
                    with self.subTest(report=path):
                        self.check_run(run)


def load_report(path):
    try:
        report = json.loads(Path(path).read_text(encoding="utf-8"))
    except UnicodeDecodeError:
        sys.exit(fail(f"{path} is not UTF-8"))
    except (ValueError, RecursionError):
        sys.exit(fail(f"{path} is not valid JSON"))
    except OSError as error:
        sys.exit(fail(f"{path}: {error.strerror}"))
    if not isinstance(report, dict) or not isinstance(report.get("runs"), dict) or type(report.get("count")) is not int:
        sys.exit(fail(f"{path} is not a stress-chat report with a count and runs"))
    for rate, run in report["runs"].items():
        if not isinstance(run, dict):
            sys.exit(fail(f"{path} has an invalid run for rate {rate!r}"))
        for direction, id_field in (("up", "min_id"), ("down", "max_id")):
            sample = run.get(direction)
            if (not isinstance(sample, dict) or type(sample.get("endpoint_seen")) is not bool
                    or id_field not in sample or type(sample[id_field]) not in (int, type(None))):
                sys.exit(fail(f"{path} has an invalid {direction} measurement for rate {rate!r}"))
    return report


def fail(message):
    sys.stderr.write(f"check_history.py: {message}\n")
    return 2


if __name__ == "__main__":
    UpdatingHistory.live = len(sys.argv) == 1
    UpdatingHistory.runs = {}
    for path in sys.argv[1:]:
        report = load_report(path)
        if report["count"] != 300:
            sys.exit("This test needs the 300-message history")
        for rate, run in report["runs"].items():
            UpdatingHistory.runs.setdefault(rate, []).append((path, run))
    unittest.main(argv=sys.argv[:1])
