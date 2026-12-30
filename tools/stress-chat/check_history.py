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
        self.assertTrue(run["down"]["endpoint_seen"], "Did not return to the live edge")
        self.assertGreater(run["down"]["max_id"], 300, "Never saw an arrival")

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
    except ValueError:
        sys.exit(fail(f"{path} is not valid JSON"))
    except OSError as error:
        sys.exit(fail(f"{path}: {error.strerror}"))
    runs = report.get("runs") if isinstance(report, dict) else None
    def valid_run(run):
        if not isinstance(run, dict):
            return False
        up, down = run.get("up"), run.get("down")
        return (
            isinstance(up, dict)
            and isinstance(down, dict)
            and isinstance(up.get("endpoint_seen"), bool)
            and isinstance(down.get("endpoint_seen"), bool)
            and isinstance(up.get("min_id"), int)
            and isinstance(down.get("max_id"), int)
        )

    valid_runs = isinstance(runs, dict) and all(valid_run(run) for run in runs.values())
    if not isinstance(report, dict) or not valid_runs or "count" not in report:
        sys.exit(fail(f"{path} is not a stress-chat report with a count and runs"))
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
