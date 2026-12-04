import argparse
import json
import math
import os
from pathlib import Path
import re
import statistics
import subprocess
import threading
import time


SUITES = ("standard", "sparse", "parity", "burst", "day-boundary", "open", "reopen", "send", "send-media", "avatars", "idle")
FIXTURES = ("ordinary", "alternating", "service-media", "idle-control", "rich")
GATED = ("mainMInstr", "processMInstr", "wallMs", "p25FrameMInstr", "p75FrameMInstr", "totalMInstr", "idleWakeups")
BUILD_PROCESSES = ("swift-frontend", "swift-build", "xcodebuild")
FIELD = re.compile(r"(\w+)=(\S+)")


def number(text):
    try:
        value = float(text)
    except ValueError:
        return None
    return value if math.isfinite(value) else None


def fields(line):
    return {key: value for key, value in FIELD.findall(line)}


def numeric(values, skip=()):
    result = {}
    for key, text in values.items():
        if key in skip:
            continue
        value = number(text)
        if value is not None:
            result[key] = value
    return result


def unique(events, name):
    if name not in events:
        return name
    index = 2
    while f"{name}#{index}" in events:
        index += 1
    return f"{name}#{index}"


def parse(stdout, suite):
    events = {}
    counters = {}
    anchors = []
    opens = []
    for line in stdout.splitlines():
        if line.startswith("chatupdate event="):
            values = fields(line)
            name = unique(events, values["event"])
            if values.get("success") != "true":
                raise RuntimeError(f"event {name} did not succeed: {line}")
            measured = numeric(values, skip=("event", "success"))
            events[name] = {key: measured[key] for key in GATED if key in measured}
            counters[name] = {key: value for key, value in measured.items() if key not in GATED}
        elif line.startswith("chatupdate open="):
            values = fields(line)
            opens.append((values.get("temperature"), numeric(values, skip=("temperature",))))
        elif line.startswith("chatupdate anchor="):
            anchors.append(line[len("chatupdate "):])
        elif line.startswith("chatupdate sendmedia kind=") and " success=" in line:
            values = fields(line)
            counters[unique(counters, "sendmedia-" + values["kind"])] = numeric(values, skip=("kind",))
        elif line.startswith("floatav update="):
            values = fields(line)
            name = unique(events, "update-" + values["update"])
            measured = numeric(values, skip=("update",))
            events[name] = {key: measured[key] for key in GATED if key in measured}
            counters[name] = {key: value for key, value in measured.items() if key not in GATED}
        elif line.startswith("floatav perf="):
            values = fields(line)
            name = unique(events, "perf-" + values["perf"])
            measured = numeric(values, skip=("perf",))
            events[name] = {key: measured[key] for key in GATED if key in measured}
            counters[name] = {key: value for key, value in measured.items() if key not in GATED}
        elif line.startswith("floatav loadmore="):
            values = fields(line)
            counters[unique(counters, "loadmore-" + values["loadmore"])] = numeric(values, skip=("loadmore", "passed"))
    if suite in ("open", "reopen"):
        phases = {"cold": [values for temperature, values in opens if temperature == "cold"],
                  "warm": [values for temperature, values in opens if temperature == "warm"]}
        for temperature, rows in phases.items():
            if not rows:
                continue
            for part in ("first", "complete"):
                mapping = {"mainMInstr": f"{part}MInstr", "processMInstr": f"{part}ProcessMInstr", "wallMs": f"{part}WallMs"}
                event = {}
                for metric, key in mapping.items():
                    samples = [row[key] for row in rows if key in row]
                    if samples:
                        event[metric] = statistics.median(samples)
                events[f"open-{temperature}-{part}"] = event
                commits = [row[f"{part}CACommits"] for row in rows if f"{part}CACommits" in row]
                if commits:
                    counters[f"open-{temperature}-{part}"] = {"caCommits": statistics.median(commits)}
    return {"events": events, "counters": counters, "anchors": anchors}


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


def run(route, combo, timing_only, timeout):
    binary, repo, environment = route
    suite, fixture, window, messages, opens = combo
    command = [str(binary), "--chat-update-bench", str(messages), "--suite", suite, "--fixture", fixture, "--window", str(window)]
    if opens is not None and suite in ("open", "reopen"):
        command += ["--opens", str(opens)]
    if timing_only:
        command.append("--timing-only")
    result = subprocess.run(command, env=dict(os.environ, SCREENLAB_REPO=str(repo), **environment),
                            capture_output=True, text=True, check=False, timeout=timeout)
    if result.returncode != 0:
        tail = "\n".join(result.stdout.splitlines()[-40:])
        raise RuntimeError(f"{' '.join(command)} exited {result.returncode}\n{tail}\n{result.stderr[-4000:]}")
    parsed = parse(result.stdout, suite)
    if not parsed["events"] and not parsed["counters"]:
        raise RuntimeError(f"{' '.join(command)} printed no events\n{result.stdout[-4000:]}")
    return parsed


def key(combo):
    suite, fixture, window, _, _ = combo
    return f"{suite}/{fixture}/w{window}"


def environment_pairs(values, parser):
    result = {}
    for item in values or []:
        name, separator, value = item.partition("=")
        if not separator or not name:
            parser.error(f"expected KEY=VALUE, got {item}")
        result[name] = value
    return result


def summarize(rounds, combo_key, sides):
    summary = {}
    missing = []
    printed = {}
    for round_data in rounds:
        for side in sides:
            for event, metrics in round_data[side]["combos"][combo_key]["events"].items():
                printed.setdefault(event, [])
                for metric in metrics:
                    if metric not in printed[event]:
                        printed[event].append(metric)
    if not any(printed.values()):
        missing.append(f"{combo_key}: no gated event")
    for event, metrics in printed.items():
        entry = {}
        for metric in metrics:
            series = {side: [round_data[side]["combos"][combo_key]["events"].get(event, {}).get(metric) for round_data in rounds] for side in sides}
            absent = [f"{side} round {index + 1}" for side, values in series.items() for index, value in enumerate(values) if value is None]
            if absent:
                missing.append(f"{combo_key}:{event}.{metric} missing in {', '.join(absent)}")
                continue
            base, repeat = series["base"], series["repeat"]
            item = {"baseMedian": statistics.median(base), "repeatMedian": statistics.median(repeat),
                    "aaBand": max(abs(second - first) for first, second in zip(base, repeat))}
            if "change" in series:
                change = series["change"]
                item.update(changeMedian=statistics.median(change),
                            pairedDelta=statistics.median(second - first for first, second in zip(base, change)))
            entry[metric] = item
        summary[event] = entry
    return summary, missing


def main():
    parser = argparse.ArgumentParser(description="Chat update bench A/B: base, change and repeat in seven alternating rounds")
    parser.add_argument("base", type=Path)
    parser.add_argument("change", type=Path, nargs="?")
    parser.add_argument("--base-repo", type=Path, default=Path.cwd())
    parser.add_argument("--change-repo", type=Path, default=Path.cwd())
    parser.add_argument("--base-env", action="append", metavar="KEY=VALUE")
    parser.add_argument("--change-env", action="append", metavar="KEY=VALUE")
    parser.add_argument("--suites", default="standard")
    parser.add_argument("--fixtures", default="ordinary")
    parser.add_argument("--windows", default="50")
    parser.add_argument("--messages", type=int, help="messages seeded (default: the larger of 200 and the window)")
    parser.add_argument("--opens", type=int, help="opens of the open and reopen suites (default: the bench's)")
    parser.add_argument("--load-limit", type=float, default=4)
    parser.add_argument("--wait-seconds", type=int, default=3600)
    parser.add_argument("--poll-seconds", type=float, default=60)
    parser.add_argument("--ignore-builds", action="store_true", help="do not wait for swift-frontend, swift-build and xcodebuild to exit")
    parser.add_argument("--timeout", type=int, default=900)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()

    suites = [value for value in args.suites.split(",") if value]
    fixtures = [value for value in args.fixtures.split(",") if value]
    try:
        windows = [int(value) for value in args.windows.split(",") if value]
    except ValueError:
        parser.error("--windows takes a comma-separated list of row counts")
    unknown = [value for value in suites if value not in SUITES] + [value for value in fixtures if value not in FIXTURES]
    if unknown or not suites or not fixtures or not windows:
        parser.error(f"unknown or empty suites or fixtures: {unknown}")
    if any(not 2 <= window <= 10_032 for window in windows):
        parser.error("windows must lie in 2…10032")
    combos = []
    for window in windows:
        messages = args.messages or max(200, window)
        if not 20 <= messages <= 10_000:
            parser.error("messages must lie in 20…10000")
        for suite in suites:
            for fixture in fixtures:
                combos.append((suite, fixture, window, messages, args.opens))

    routes = {"base": (args.base.resolve(), args.base_repo.resolve(), environment_pairs(args.base_env, parser))}
    routes["repeat"] = routes["base"]
    if args.change:
        routes["change"] = (args.change.resolve(), args.change_repo.resolve(), environment_pairs(args.change_env, parser))
    order = ("base", "change", "repeat") if args.change else ("base", "repeat")
    rounds = []
    retries = []
    report = {
        "kind": "A/B" if args.change else "A/A", "runs": 7, "loadLimit": args.load_limit,
        "routes": {side: {"binary": str(route[0]), "repo": str(route[1]), "env": route[2]} for side, route in routes.items()},
        "combos": [{"key": key(combo), "suite": combo[0], "fixture": combo[1], "window": combo[2], "messages": combo[3]} for combo in combos],
        "detailed": {}, "rounds": rounds, "retries": retries,
    }

    for side in ("base", "change") if args.change else ("base",):
        detailed = {}
        for combo in combos:
            start = wait_for_quiet(args.load_limit, args.wait_seconds, args.ignore_builds, args.poll_seconds)
            with BuildWatch(args.ignore_builds) as watch:
                result = run(routes[side], combo, False, args.timeout)
            detailed[key(combo)] = dict(result, loadStart=start, loadEnd=os.getloadavg()[0], buildsSeen=sorted(watch.seen))
        report["detailed"][side] = detailed
        args.out.write_text(json.dumps(report, indent=2) + "\n")
        print(f"detailed run {side} done", flush=True)

    for index in range(7):
        round_deadline = time.monotonic() + args.wait_seconds
        attempt = 0
        while True:
            attempt += 1
            samples = {}
            quiet = True
            for side in order if index % 2 == 0 else tuple(reversed(order)):
                start = wait_for_quiet(args.load_limit, args.wait_seconds, args.ignore_builds, args.poll_seconds)
                with BuildWatch(args.ignore_builds) as watch:
                    results = {key(combo): run(routes[side], combo, True, args.timeout) for combo in combos}
                end = os.getloadavg()[0]
                samples[side] = {"loadStart": start, "loadEnd": end, "buildsSeen": sorted(watch.seen), "combos": results}
                if end >= args.load_limit or watch.seen:
                    quiet = False
                    break
            if quiet:
                break
            retries.append({"round": index + 1, "attempt": attempt, "side": side, "loadEnd": end, "buildsSeen": sorted(watch.seen)})
            print(f"round {index + 1} attempt {attempt} was not quiet (load limit {args.load_limit:.2f}, builds seen {sorted(watch.seen)})", flush=True)
            if time.monotonic() >= round_deadline:
                args.out.write_text(json.dumps(report, indent=2) + "\n")
                raise RuntimeError(f"round {index + 1} found no quiet window in {args.wait_seconds} s ({attempt} attempts)")
        rounds.append(samples)
        args.out.write_text(json.dumps(report, indent=2) + "\n")
        print(f"round {index + 1}/7", flush=True)

    sides = order
    summary = {}
    missing = []
    for combo in combos:
        summary[key(combo)], absent = summarize(rounds, key(combo), sides)
        missing += absent
    report.update(summary=summary, missing=missing)
    if not args.change:
        args.out.write_text(json.dumps(report, indent=2) + "\n")
        print(json.dumps({"summary": summary, "missing": missing}, indent=2))
        return int(bool(missing))
    improvements = []
    regressions = []
    for combo_key, events in summary.items():
        for event, metrics in events.items():
            for metric, entry in metrics.items():
                label = f"{combo_key}:{event}.{metric}"
                if entry["pairedDelta"] < -entry["aaBand"]:
                    improvements.append(label)
                elif entry["pairedDelta"] > entry["aaBand"]:
                    regressions.append(label)
    report.update(improvements=improvements, regressions=regressions)
    args.out.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({"improvements": improvements, "regressions": regressions, "missing": missing}, indent=2))
    return int(bool(regressions or missing))


if __name__ == "__main__":
    raise SystemExit(main())
