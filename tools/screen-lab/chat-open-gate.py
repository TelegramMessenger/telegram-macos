import argparse
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import threading
import time


INSTRUCTIONS = ("firstMInstr", "completeMInstr", "openMInstr")
MEMORY = ("firstFootprintKiB", "footprintKiB", "peakKiB", "afterCloseKiB")
TIMING = ("firstWallMs",)
METRICS = INSTRUCTIONS + MEMORY + TIMING
BUILD_PROCESSES = ("swift-frontend", "swift-build", "xcodebuild")


def measure(binary, repo, messages, opens):
    result = subprocess.run(
        [str(binary), "--perf-side", "loom", "chatopen", str(messages), str(opens)],
        env=dict(os.environ, SCREENLAB_REPO=str(repo)),
        capture_output=True, text=True, check=False, timeout=120,
    )
    rows = []
    if result.returncode == 0:
        for line in result.stdout.splitlines():
            fields = line.split()
            if len(fields) < 4 or fields[0] != "chatopen" or fields[1] not in ("first", "warm"):
                continue
            values = {key: float(value) for key, value in (field.split("=", 1) for field in fields[3:])}
            rows.append((fields[1], int(fields[2]), values))
    expected = [("first" if index == 1 else "warm", index) for index in range(1, opens + 1)]
    if [(phase, index) for phase, index, _ in rows] != expected:
        raise RuntimeError(f"{binary} did not complete the chat-open trace\n{result.stdout}\n{result.stderr}")
    for phase, index, values in rows:
        row_count = values.get("rows", 0)
        if not math.isfinite(row_count) or row_count < messages or any(
            not math.isfinite(values.get(key, math.nan)) or values[key] <= 0 for key in METRICS
        ):
            raise RuntimeError(f"{binary} recorded incomplete metrics for {phase} open {index}: {values}")
    first = {key: rows[0][2][key] for key in METRICS}
    warm = {key: statistics.median(row[2][key] for row in rows[1:]) for key in METRICS}
    return {"first": first, "warm": warm}


def build_processes():
    running = []
    for name in BUILD_PROCESSES:
        result = subprocess.run(["pgrep", "-x", name], capture_output=True, text=True, check=False)
        if result.returncode == 0:
            running.append(name)
    return running


def wait_for_quiet(limit, max_wait, ignore_builds, poll_seconds):
    deadline = time.monotonic() + max_wait
    while True:
        load = os.getloadavg()[0]
        builds = [] if ignore_builds else build_processes()
        if load < limit and not builds:
            return load
        if time.monotonic() >= deadline:
            raise RuntimeError(f"no quiet window: 1-minute load {load:.2f} (limit {limit:.2f}), builds {builds}")
        time.sleep(poll_seconds)


class BuildWatch:
    def __init__(self, ignore_builds, interval=2.0):
        self.ignore_builds = ignore_builds
        self.interval = interval
        self.seen = set()
        self.stopped = threading.Event()
        self.thread = None

    def __enter__(self):
        if not self.ignore_builds:
            self.thread = threading.Thread(target=self.poll, daemon=True)
            self.thread.start()
        return self

    def poll(self):
        while not self.stopped.wait(self.interval):
            self.seen.update(build_processes())

    def __exit__(self, *exception):
        self.stopped.set()
        if self.thread is not None:
            self.thread.join()
            self.seen.update(build_processes())
        return False


def summarize(rounds, phase, metric):
    base = [round_data["base"]["metrics"][phase][metric] for round_data in rounds]
    repeat = [round_data["repeat"]["metrics"][phase][metric] for round_data in rounds]
    band = max(abs(second - first) for first, second in zip(base, repeat))
    summary = {"baseMedian": statistics.median(base), "aaBand": band}
    if metric in TIMING:
        summary["baseP95"] = sorted(base)[math.ceil(0.95 * len(base)) - 1]
    if "change" in rounds[0]:
        change = [round_data["change"]["metrics"][phase][metric] for round_data in rounds]
        delta = statistics.median(second - first for first, second in zip(base, change))
        summary.update(changeMedian=statistics.median(change), pairedDelta=delta)
        if metric in TIMING:
            summary["changeP95"] = sorted(change)[math.ceil(0.95 * len(change)) - 1]
    return summary


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("base", type=Path)
    parser.add_argument("change", type=Path, nargs="?")
    parser.add_argument("--base-repo", type=Path, default=Path.cwd())
    parser.add_argument("--change-repo", type=Path, default=Path.cwd())
    parser.add_argument("--messages", type=int, default=80)
    parser.add_argument("--opens", type=int, default=3)
    parser.add_argument("--load-limit", type=float, default=15)
    parser.add_argument("--wait-seconds", type=int, default=3600)
    parser.add_argument("--poll-seconds", type=float, default=60)
    parser.add_argument("--ignore-builds", action="store_true", help="do not wait for swift-frontend, swift-build and xcodebuild to exit")
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    if not 20 <= args.messages <= 1000 or args.opens < 2:
        parser.error("use 20 to 1000 messages and at least 2 opens")

    base = args.base.resolve(), args.base_repo.resolve()
    routes = {"base": base, "repeat": base}
    if args.change:
        routes["change"] = args.change.resolve(), args.change_repo.resolve()
    rounds = []
    retries = []
    report = {
        "messages": args.messages, "opens": args.opens, "loadLimit": args.load_limit,
        "routes": {side: list(map(str, route)) for side, route in routes.items()},
        "rounds": rounds, "retries": retries,
    }
    order = ("base", "change", "repeat") if args.change else ("base", "repeat")
    for index in range(7):
        round_deadline = time.monotonic() + args.wait_seconds
        attempt = 0
        while True:
            attempt += 1
            samples = {}
            for side in order if index % 2 == 0 else reversed(order):
                start = wait_for_quiet(args.load_limit, args.wait_seconds, args.ignore_builds, args.poll_seconds)
                with BuildWatch(args.ignore_builds) as watch:
                    metrics = measure(*routes[side], args.messages, args.opens)
                end = os.getloadavg()[0]
                samples[side] = {"loadStart": start, "loadEnd": end, "buildsSeen": sorted(watch.seen), "metrics": metrics}
                if end >= args.load_limit or watch.seen:
                    break
            if len(samples) == len(order) and all(sample["loadEnd"] < args.load_limit and not sample["buildsSeen"] for sample in samples.values()):
                break
            retries.append({"round": index + 1, "attempt": attempt, "side": side, "loadEnd": end, "buildsSeen": sorted(watch.seen)})
            print(f"round {index + 1} attempt {attempt} was not quiet (load limit {args.load_limit:.2f}, builds seen {sorted(watch.seen)})", flush=True)
            if time.monotonic() >= round_deadline:
                args.out.write_text(json.dumps(report, indent=2) + "\n")
                raise RuntimeError(f"round {index + 1} found no quiet window in {args.wait_seconds} s ({attempt} attempts)")
        rounds.append(samples)
        args.out.write_text(json.dumps(report, indent=2) + "\n")

    summary = {phase: {key: summarize(rounds, phase, key) for key in METRICS} for phase in ("first", "warm")}
    if not args.change:
        report["summary"] = summary
        args.out.write_text(json.dumps(report, indent=2) + "\n")
        print(json.dumps(summary, indent=2))
        return 0
    improvements = []
    regressions = []
    for phase, metrics in summary.items():
        for key in METRICS:
            entry = metrics[key]
            if entry["pairedDelta"] < -entry["aaBand"]:
                improvements.append(f"{phase}.{key}")
            elif entry["pairedDelta"] > entry["aaBand"]:
                regressions.append(f"{phase}.{key}")

    report.update(summary=summary, improvements=improvements, regressions=regressions)
    args.out.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({"summary": summary, "improvements": improvements, "regressions": regressions}, indent=2))
    return int(bool(regressions))


if __name__ == "__main__":
    raise SystemExit(main())
