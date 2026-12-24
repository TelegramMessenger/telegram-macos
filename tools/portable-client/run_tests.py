import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

TREE = Path(__file__).resolve().parent
NAME = re.compile(r"^(\w+)\.(\w+)/(\w+)", re.M)
RESULT = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (passed|failed|skipped) \(([\d.]+) seconds\)")


def listed(text):
    return ["{}.{}/{}".format(*match) for match in NAME.findall(text)]


def results(text):
    return [(f"{module}.{kind}/{name}", outcome, float(seconds)) for module, kind, name, outcome, seconds in RESULT.findall(text)]


def balance(tests, times, count):
    known = [times[test] for test in tests if test in times]
    usual = sum(known) / len(known) if known else 1.0
    weights = Counter()
    for test in tests:
        weights[test.split("/")[0]] += times.get(test, usual)
    shards, loads = [[] for _ in range(count)], [0.0] * count
    for kind, weight in sorted(weights.items(), key=lambda item: (-item[1], item[0])):
        least = loads.index(min(loads))
        loads[least] += weight
        shards[least].append(kind)
    return [shard for shard in shards if shard]


def problems(expected, codes, ran):
    counts = Counter(name for name, _, _ in ran)
    found = [f"{name} exited with {code}" for name, code in codes if code]
    found += [f"{name} failed" for name, outcome, _ in ran if outcome == "failed"]
    found += [f"{name} did not finish" for name in expected if not counts[name]]
    found += [f"{name} ran {counts[name]} times" for name in counts if counts[name] > 1]
    found += [f"{name} is not in the list" for name in counts if name not in set(expected)]
    if len(ran) != len(expected):
        found.append(f"{len(ran)} tests ran, {len(expected)} are listed")
    return found


def run_shard(number, kinds, products, xctest, scratch, logs, limit):
    folder = scratch / str(number)
    (folder / "home").mkdir(parents=True)
    environment = dict(os.environ, TMPDIR=f"{folder}/", HOME=str(folder / "home"), CFFIXED_USER_HOME=str(folder / "home"))
    bundles = defaultdict(list)
    for kind in kinds:
        bundles[kind.split(".")[0]].append(kind)
    codes, ran = [], []
    for bundle, names in bundles.items():
        log = logs / f"{number}-{bundle}.log"
        with log.open("wb") as output:
            process = subprocess.Popen([xctest, "-XCTest", ",".join(names), str(products / f"{bundle}.xctest")], cwd=TREE, env=environment, stdout=output, stderr=subprocess.STDOUT)
            timer = threading.Timer(limit, process.kill)
            timer.start()
            code = process.wait()
            timer.cancel()
        codes.append((f"process {number} ({bundle}, {log})", code))
        ran += results(log.read_text(errors="replace"))
    return codes, ran


def main():
    parser = argparse.ArgumentParser(description="Builds the client's tests once and runs their classes in several processes (macOS)")
    parser.add_argument("--processes", type=int, default=4)
    parser.add_argument("--jobs", type=int)
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--limit", type=float, default=1200, help="seconds one process may take")
    arguments = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("this runner needs xctest from Xcode; use swift test here")
    if not arguments.skip_build:
        subprocess.run(["swift", "build", "--build-tests", *(["-j", str(arguments.jobs)] if arguments.jobs else [])], cwd=TREE, check=True)
    products = Path(subprocess.check_output(["swift", "build", "--show-bin-path"], cwd=TREE, text=True).strip())
    xctest = subprocess.check_output(["xcrun", "--find", "xctest"], text=True).strip()
    expected = listed(subprocess.check_output(["swift", "test", "list", "--skip-build"], cwd=TREE, text=True))
    if not expected:
        sys.exit("no tests are listed")
    stored, logs = TREE / ".build/client-test-times.json", TREE / ".build/client-test-logs"
    times = json.loads(stored.read_text()) if stored.exists() else {}
    shutil.rmtree(logs, ignore_errors=True)
    logs.mkdir(parents=True)
    shards, started = balance(expected, times, max(1, arguments.processes)), time.monotonic()
    scratch = Path(tempfile.mkdtemp(prefix="tg-", dir="/tmp")).resolve()
    try:
        with ThreadPoolExecutor(len(shards)) as pool:
            done = list(pool.map(lambda shard: run_shard(*shard, products, xctest, scratch, logs, arguments.limit), enumerate(shards)))
    finally:
        shutil.rmtree(scratch, ignore_errors=True)
    codes, ran = [code for shard in done for code in shard[0]], [test for shard in done for test in shard[1]]
    found = problems(expected, codes, ran)
    stored.write_text(json.dumps({name: times[name] for name in expected if name in times} | {name: seconds for name, _, seconds in ran}, indent=1, sort_keys=True))
    print("\n".join(found + [f"{len(ran)} of {len(expected)} tests in {len(shards)} processes, {time.monotonic() - started:.0f} s, logs in {logs}"]))
    sys.exit(1 if found else 0)


if __name__ == "__main__":
    main()
