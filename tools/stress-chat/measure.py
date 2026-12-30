import json
import math
import os
import platform
import subprocess
import sys
import time
from pathlib import Path

import launcher


def seconds(value):
    total = 0.0
    for part in value.split(":"):
        total = 60 * total + float(part)
    return total


def process(pid):
    def read(*args):
        return subprocess.check_output(["ps", *args, "-p", str(pid)], text=True, env=dict(os.environ, LC_ALL="C")).splitlines()
    main = read("-M")[1].split()
    cpu, rss = read("-o", "time=,rss=")[0].split()
    return {"time": time.monotonic(), "cpu": seconds(cpu), "main": seconds(main[6]) + seconds(main[7]), "memory": int(rss) / 1024}


def visible_ids(meta):
    for row in meta["rows"]:
        yield row[0]
        if len(row) == 2:
            yield row[1]
        elif len(row) > 8:
            yield row[8]


def endpoint(samples, direction, count):
    for sample in samples:
        meta = sample[8]
        if direction == "up":
            if 1 in visible_ids(meta):
                return True
        elif meta.get("offset", sample[1]) <= 1 and max(visible_ids(meta), default=0) >= count:
            return True
    return False


def summarize(groups):
    intervals = []
    ticks = []
    redraws = {}
    ids = set()
    window_size = None
    headless = None
    for group in groups:
        samples = group["samples"]
        if not samples or len(samples[0]) < 9 or not samples[0][8].get("loom"):
            raise ValueError("No history telemetry from tgdev. Check that the stress chat is visible and the app is built from this checkout")
        timestamps = [sample[0] for sample in samples]
        if any(type(value) not in (int, float) or not math.isfinite(value) for value in timestamps):
            raise ValueError("Invalid sampler timestamp. Measure the gesture again")
        tick_intervals = [(b - a) * 1000 for a, b in zip(timestamps, timestamps[1:])]
        if any(not math.isfinite(delta) or delta <= 0 for delta in tick_intervals):
            raise ValueError("Sampler timestamps must increase within each gesture. Measure the gesture again")
        ticks.extend(tick_intervals)
        shown = [sample[0] for sample in samples if not sample[6]]
        if len(shown) < 2:
            raise ValueError("Each gesture needs two fresh presentation samples. Keep the chat visible during the run")
        intervals.extend((b - a) * 1000 for a, b in zip(shown, shown[1:]))
        for name, value in samples[-1][8]["loom"].items():
            redraws[name] = redraws.get(name, 0) + value - samples[0][8]["loom"][name]
        for sample in samples:
            meta = sample[8]
            source = bool(meta.get("headless"))
            if headless is not None and source != headless:
                raise ValueError("Sampler source changed during measurement. Use only one frame sampler for the whole run")
            headless = source
            ids.update(visible_ids(meta))
            size = meta.get("bounds", [])[4:6]
            if window_size is not None and size != window_size:
                raise ValueError("Window size changed during measurement. Keep the same size for the whole run")
            window_size = size
    if not intervals:
        raise ValueError("No fresh presentation samples. Keep the chat visible during the run")
    intervals.sort()
    numbers = {f"p{p}_ms": round(intervals[math.ceil(len(intervals) * p / 100) - 1], 2) for p in (50, 95, 99)}
    numbers.update(source="headless sampler" if headless else "presentation sampler",
                   dropped_120hz=sum(max(0, round(delta * 0.12) - 1) for delta in intervals), intervals=len(intervals),
                   sampler_p95_ms=round(sorted(ticks)[math.ceil(len(ticks) * 0.95) - 1], 2),
                   min_id=min(ids, default=None), max_id=max(ids, default=None), loom=redraws)
    if len(window_size) == 2:
        numbers["window_size"] = window_size
    return numbers


def fling(direction="up", velocity=22000, finger=130, settle=180, mode="stress-measure"):
    for attempt in range(5):
        try:
            result = launcher.dev("fling", "--id", "history", "--sample", "--probe", mode, "--direction", direction,
                                  "--velocity", velocity, "--finger", finger, "--settle", settle, "--hz", 120, "--decay", 0.995, "--stop", 670)
            if result.get("interrupted"):
                raise ValueError(f"{mode} was interrupted. Keep the chat visible and run one gesture at a time")
            result["retries"] = attempt
            return result
        except ValueError as error:
            if "Element history not found" not in str(error) or attempt == 4:
                raise
            time.sleep(0.4)


def rust_draws(lines):
    result = {"all": 0, "history": 0, "history_ms": 0.0, "reasons": {}}
    for line in lines:
        columns = line.split("\t")
        if len(columns) != 4:
            continue
        signature, reason, _, elapsed = columns
        result["all"] += 1
        _, dot, states = signature.rpartition(".")
        if dot and ",rows,chromeHover," in f",{states},":
            result["history"] += 1
            result["history_ms"] += float(elapsed)
            result["reasons"][reason] = 1 + result["reasons"].get(reason, 0)
    result["history_ms"] = round(result["history_ms"], 2)
    return result


def run_phase(pid, action, count):
    groups = []
    offset = launcher.REDRAWS.stat().st_size
    before = process(pid)
    rss = [before["memory"]]
    reached = False
    interruption = None
    while True:
        try:
            group = fling(settle=5000, mode="stress-rest") if action == "rest" else fling(action, velocity=30000, finger=210, settle=290)
        except ValueError as error:
            if "Element history not found" not in str(error) or not groups:
                raise
            interruption = str(error)
            current = process(pid)
            break
        current = process(pid)
        rss.append(current["memory"])
        if not group.get("samples") or any(len(s) < 9 or "rows" not in s[8] for s in group["samples"]):
            interruption = "tgdev fling lost the chat history"
            if not groups:
                raise ValueError(interruption)
            break
        groups.append(group)
        if action == "rest":
            break
        reached = endpoint(group["samples"], action, count)
        if reached or current["time"] - before["time"] >= 24:
            break
    numbers = summarize(groups)
    if interruption:
        numbers["interrupted"] = interruption
    numbers["loading_retries"] = sum(group["retries"] for group in groups)
    with launcher.REDRAWS.open("rb") as file:
        file.seek(offset)
        numbers["rust_batches"] = rust_draws(file.read().decode(errors="replace").splitlines())
    elapsed = current["time"] - before["time"]
    numbers.update(flings=len(groups) if action != "rest" else 0, elapsed_s=round(elapsed, 2), main_ms=round((current["main"] - before["main"]) * 1000, 1),
                   cpu_pct=round((current["cpu"] - before["cpu"]) * 100 / elapsed, 1), rss_mib=round(max(rss), 1))
    if action != "rest":
        numbers["endpoint_seen"] = reached
    return numbers


def comparison(previous, current):
    deltas = {}
    for key in ("p50_ms", "p95_ms", "p99_ms", "dropped_120hz", "cpu_pct", "main_ms", "rss_mib"):
        if key not in previous or key not in current:
            continue
        change = current[key] - previous[key]
        if previous[key]:
            deltas[key] = f"{change * 100 / previous[key]:+.1f}%"
        else:
            deltas[key] = f"{change:+.2f}"
    return deltas


def compare_phase(previous, current, action, *, arrival_after=None):
    if previous.get("source") != current.get("source"):
        raise ValueError("The reports used different frame samplers")
    if not previous.get("window_size") or not current.get("window_size"):
        raise ValueError("Missing window size. Measure both reports again with the current tool")
    if previous["window_size"] != current["window_size"]:
        raise ValueError("The reports used different window sizes")
    if action != "rest" and not all(item.get("full_history", item.get("endpoint_seen")) for item in (previous, current)):
        return "incomplete"
    if action == "down" and arrival_after is not None and any((item.get("max_id") or 0) <= arrival_after for item in (previous, current)):
        return "incomplete"
    if current["p95_ms"] == previous["p95_ms"]:
        return "unchanged"
    return "faster" if current["p95_ms"] < previous["p95_ms"] else "slower"


def valid_intervals(phase):
    p95 = phase["p95_ms"]
    p50 = phase.get("p50_ms", p95)
    p99 = phase.get("p99_ms", p95)
    for value in (p50, p95, p99, phase.get("sampler_p95_ms", p95)):
        if type(value) not in (int, float) or not 0 < value <= sys.float_info.max:
            return False
    return p50 <= p95 <= p99


def report_path(output, baseline):
    candidates = [output] if output else [launcher.CACHE / "measure.json", launcher.CACHE / "comparison.json"]
    for path in candidates:
        if not baseline or not path.exists() or not path.samefile(baseline):
            return path
    raise ValueError("Choose a separate file for --output")


def measure(args):
    app = launcher.application(args.app, sampling=True) if launcher.MAC else None
    if app is None or "gpui" in app.name.lower():
        raise ValueError("This host has --sample but no tgdev presentation sampler. Use open to scroll by hand")
    old = json.loads(Path(args.compare).read_text()) if args.compare else {}
    report = {"system": platform.platform(), "count": args.count, "only": args.only, "without": args.without,
              "night": args.night, "channel": args.channel, "hard": args.hard, "app": str(app), "runs": {}}
    report["photo_pool"] = getattr(args, "photo_pool", None) or 0
    if args.compare and type(old.get("photo_pool")) is not int:
        raise ValueError("The old report has no valid photo-pool size. Measure the baseline again with the current tool")
    if args.compare and old["photo_pool"] != report["photo_pool"]:
        raise ValueError("The reports use different photo fixtures. Use the same --photo-pool setting for both")
    if args.compare and any(report[k] != old.get(k) for k in ("count", "only", "without", "channel", "hard", "night")):
        raise ValueError("The old report used a different history. Use the same count, filters, channel and hard mode")
    output = report_path(args.output, args.compare)
    output.parent.mkdir(parents=True, exist_ok=True)
    rates = launcher.rates(args, [0, 10, 100])
    actions = ("rest", "up", "down")
    if args.compare:
        for rate in rates:
            run = old.get("runs", {}).get(str(rate))
            if run is None:
                raise ValueError("The old report has no matching rate. Use --rate for a matching run")
            for action in actions:
                phase = run.get(action)
                if not isinstance(phase, dict) or "p95_ms" not in phase:
                    raise ValueError(f"The old report is incomplete at rate {rate}: missing {action} measurement")
                if not valid_intervals(phase):
                    raise ValueError(f"Invalid frame intervals in the old report at rate {rate} for {action}. Measure the baseline again")
            if any(not run[action].get("window_size") for action in actions):
                raise ValueError(f"Missing window size at rate {rate}. Measure the old report again with the current tool")
    for rate in rates:
        with launcher.session(args, rate) as pid:
            time.sleep(2)
            runs = report["runs"][str(rate)] = {}
            for action in actions:
                numbers = runs[action] = run_phase(pid, action, args.count)
                if action != "rest":
                    numbers["full_history"] = numbers["endpoint_seen"] and runs["up"]["endpoint_seen"]
                print(f"{rate} {action}  {json.dumps(numbers)}", flush=True)
                if args.compare:
                    previous = old["runs"][str(rate)][action]
                    direction = numbers["comparison"] = compare_phase(previous, numbers, action, arrival_after=args.count if rate else None)
                    if direction == "incomplete":
                        print("Incomplete traversal. Speed comparison skipped.")
                    else:
                        numbers["change"] = comparison(previous, numbers)
                        print(f"p95 {direction}  {json.dumps(numbers['change'])}")
                output.write_text(json.dumps(report, indent=2) + "\n")
    print(output)
