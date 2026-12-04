import argparse
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import time


SCENES = ("chathistoryscroll10000drawn", "chatlist10000", "members10k", "gifts500")
PERFORMANCE = ("droppedFling", "flingWorkP95", "flingIntervalP95", "fixedMainMInstrPerFrame", "fixedHandlerMInstrPerFrame")
MEMORY = ("memoryOpen", "memoryScroll", "memoryPeak")
METRICS = PERFORMANCE + MEMORY


def measure(binary, scene, repo):
    environment = dict(os.environ, LISTBENCH_TIMER="1", LISTBENCH_FPS="120", SCREENLAB_REPO=str(repo))
    metrics = {}
    for mode in ("--scroll-gate", "--fixed-scroll"):
        result = subprocess.run(
            [str(binary), "--listbench-side", scene, "loom", mode],
            env=environment, capture_output=True, text=True, timeout=180,
        )
        if result.returncode != 0:
            raise RuntimeError(f"{binary} {scene} {mode} exited {result.returncode}\n{result.stdout}\n{result.stderr}")
        for line in result.stdout.splitlines():
            if line.startswith("lb ") and "=" in line:
                key, value = line[3:].split("=", 1)
                try:
                    metrics[key] = float(value)
                except ValueError:
                    continue
        if metrics.get("failed", 0) != 0:
            raise RuntimeError(f"{binary} {scene} {mode} could not mount\n{result.stdout}\n{result.stderr}")
    missing = [key for key in METRICS if key not in metrics or not math.isfinite(metrics[key])]
    if missing:
        raise RuntimeError(f"{binary} {scene} missing metrics {missing}")
    if (metrics.get("clockHz") != 120 or metrics.get("fixedFrames") != 1056
            or metrics.get("scrolledScreens", 0) <= 0 or metrics.get("fixedScrolledScreens", 0) <= 0
            or metrics["fixedHandlerMInstrPerFrame"] <= 0 or metrics["memoryPeak"] <= 0):
        raise RuntimeError(f"{binary} {scene} did not record a complete 120 Hz trace: {metrics}")
    return metrics


def wait_for_load(limit, max_wait):
    deadline = time.monotonic() + max_wait
    while True:
        load = os.getloadavg()[0]
        if load < limit:
            return load
        if time.monotonic() >= deadline:
            raise RuntimeError(f"1-minute load {load:.2f} stayed above {limit:.2f}")
        time.sleep(5)


def scene_summary(pairs, noise):
    result = {}
    for metric in METRICS:
        base = [pair["base"]["metrics"][metric] for pair in pairs]
        candidate = [pair["candidate"]["metrics"][metric] for pair in pairs]
        deltas = [right - left for left, right in zip(base, candidate)]
        band = max(map(abs, deltas)) if noise is None else noise[metric]["noiseBand"]
        delta = statistics.median(deltas)
        result[metric] = {
            "baseMedian": statistics.median(base), "candidateMedian": statistics.median(candidate),
            "pairedMedianDelta": delta, "noiseBand": band,
        }
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("base", type=Path)
    parser.add_argument("candidate", type=Path, nargs="?")
    parser.add_argument("--base-repo", type=Path, default=Path.cwd())
    parser.add_argument("--candidate-repo", type=Path, default=Path.cwd())
    parser.add_argument("--noise", type=Path)
    parser.add_argument("--scene", choices=SCENES, action="append")
    parser.add_argument("--load-limit", type=float, default=15)
    parser.add_argument("--wait-seconds", type=int, default=600)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    if bool(args.candidate) != bool(args.noise):
        parser.error("supply both a candidate binary and --noise for A/B, or just a base binary for A/A")

    binaries = {"base": args.base.resolve(), "candidate": (args.candidate or args.base).resolve()}
    repos = {"base": args.base_repo.resolve(), "candidate": (args.candidate_repo if args.candidate else args.base_repo).resolve()}
    noise = json.loads(args.noise.read_text()) if args.noise else None
    if noise is not None and (noise.get("kind") != "A/A" or noise.get("runs") != 7
                              or noise.get("loadLimit") != args.load_limit):
        parser.error("--noise must reference a completed seven-pair A/A report with the same load limit")
    report = {
        "kind": "A/B" if noise else "A/A", "runs": 7, "loadLimit": args.load_limit,
        "binaries": {side: str(binary) for side, binary in binaries.items()},
        "repos": {side: str(repo) for side, repo in repos.items()},
        "scenes": {},
    }
    for scene in args.scene or SCENES:
        pairs = []
        reference = noise["scenes"].get(scene, {}) if noise else {}
        if noise and (len(reference.get("pairs", [])) != 7 or "summary" not in reference):
            parser.error(f"--noise is missing a completed A/A comparison for {scene}")
        entry = {"pairs": pairs}
        report["scenes"][scene] = entry
        for index in range(7):
            order = ("base", "candidate") if index % 2 == 0 else ("candidate", "base")
            for attempt in range(3):
                pair = {}
                for side in order:
                    start_load = wait_for_load(args.load_limit, args.wait_seconds)
                    metrics = measure(binaries[side], scene, repos[side])
                    end_load = os.getloadavg()[0]
                    pair[side] = {"loadStart": start_load, "loadEnd": end_load, "metrics": metrics}
                    if end_load >= args.load_limit:
                        break
                if len(pair) == 2 and all(sample["loadEnd"] < args.load_limit for sample in pair.values()):
                    break
                print(f"{scene} pair {index + 1} attempt {attempt + 1} exceeded the load limit", flush=True)
            else:
                raise RuntimeError(f"{scene} pair {index + 1} could not run under the load limit")
            pairs.append(pair)
            print(f"{scene} pair {index + 1}/7", flush=True)
            args.out.write_text(json.dumps(report, indent=2) + "\n")
        summary = scene_summary(pairs, reference.get("summary"))
        entry["summary"] = summary
        if noise:
            regressions = [key for key in PERFORMANCE if summary[key]["pairedMedianDelta"] > summary[key]["noiseBand"]]
            regressions += [key for key in MEMORY if summary[key]["candidateMedian"] > summary[key]["baseMedian"]]
            improvements = [key for key in PERFORMANCE if summary[key]["pairedMedianDelta"] < -summary[key]["noiseBand"]]
            entry.update(regressions=regressions, improvements=improvements,
                         zeroDrops=all(pair["candidate"]["metrics"]["droppedFling"] == 0 for pair in pairs))
        args.out.write_text(json.dumps(report, indent=2) + "\n")
    if noise:
        return int(any(scene["regressions"] for scene in report["scenes"].values())
                   or not any(scene["improvements"] for scene in report["scenes"].values()))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
