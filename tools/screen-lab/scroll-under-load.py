import argparse
import contextlib
import ctypes
import math
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import time


SCENES = ("chatlist5000", "history1000", "chathistoryscroll10000drawn")
QOS = {"default": 0x15, "background": 0x09}


def burn(mode):
    system = ctypes.CDLL(None)
    qos = QOS[mode]
    if system.pthread_set_qos_class_self_np(qos, 0) or system.qos_class_self() != qos:
        raise RuntimeError(f"Could not set {mode} QoS")
    print("ready", flush=True)
    if not sys.stdin.readline():
        return
    deadline = time.monotonic() + 180
    started = time.process_time()
    while time.monotonic() < deadline and not select.select([sys.stdin], [], [], 0)[0]:
        sum(range(100000))
    print(time.process_time() - started)


@contextlib.contextmanager
def cpu_load(mode, output, clamp_workers=False):
    workers = []
    cpu_seconds = 0.0
    reaped = 0
    launcher = ["/usr/sbin/taskpolicy", "-c", "background"] if clamp_workers else []
    started = None
    try:
        if mode != "idle":
            for _ in range(os.cpu_count()):
                workers.append(subprocess.Popen(
                    [*launcher, sys.executable, __file__, "--worker", mode],
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                ))
            for worker in workers:
                if not select.select([worker.stdout], [], [], 15)[0] or worker.stdout.readline() != b"ready\n":
                    raise RuntimeError("A load worker did not start")
        print(f"workers={len(workers)} qos={mode} backgroundClamp={bool(workers and launcher)} "
              f"load1={os.getloadavg()[0]:.2f}", file=output, flush=True)
        started = time.monotonic()
        for worker in workers:
            worker.stdin.write(b"\n")
            worker.stdin.flush()
        yield
        if any(worker.poll() is not None for worker in workers):
            raise RuntimeError("A load worker exited before the measurement finished")
    finally:
        for worker in workers:
            worker.stdin.close()
        for worker in workers:
            try:
                worker.wait(timeout=2)
            except subprocess.TimeoutExpired:
                worker.kill()
                worker.wait()
            reaped += 1
            for line in worker.stdout:
                if line.strip() != b"ready":
                    cpu_seconds += float(line)
            worker.stdout.close()
        duration = time.monotonic() - started if started is not None else 0
        print(f"reaped={reaped} workerCPUSeconds={cpu_seconds:.3f} elapsedSeconds={duration:.3f}",
              file=output, flush=True)


def run(binary, repo, arguments, log, mode, clamp_workers=False):
    env = dict(os.environ, SCREENLAB_REPO=str(repo), LISTBENCH_TIMER="1",
               LISTBENCH_FPS="120", LISTBENCH_TRACE_WAITS="1")
    print(log.name, flush=True)
    with log.open("x") as output, cpu_load(mode, output, clamp_workers):
        subprocess.run([str(binary), *arguments], env=env, stdout=output,
                       stderr=subprocess.STDOUT, timeout=150, check=True)
    return log.read_text()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("base", type=Path)
    parser.add_argument("--candidate", type=Path)
    parser.add_argument("--clamp-candidate-load", action="store_true",
                        help="Apply a Darwin background QoS clamp to the candidate's CPU workers.")
    parser.add_argument("--base-repo", type=Path, default=Path.cwd())
    parser.add_argument("--candidate-repo", type=Path, default=Path.cwd())
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--modes", choices=("idle", "default", "background"), nargs="+",
                        default=("idle", "default", "background"))
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("--rounds must be positive")
    args.out.mkdir(parents=True, exist_ok=True)
    builds = [("base", args.base.resolve(), args.base_repo.resolve())]
    if args.candidate:
        builds.append(("candidate", args.candidate.resolve(), args.candidate_repo.resolve()))
    for index in range(args.rounds):
        offset = index % len(args.modes)
        for mode in args.modes[offset:] + args.modes[:offset]:
            for scene in SCENES:
                for label, binary, repo in builds[::1 if index % 2 == 0 else -1]:
                    log = args.out / f"{index + 1}-{label}-{mode}-{scene}.log"
                    output = run(binary, repo, ["--listbench-side", scene, "loom", "--scroll-gate"],
                                 log, mode, args.clamp_candidate_load and label == "candidate")
                    values = dict(line[3:].split("=", 1) for line in output.splitlines()
                                  if line.startswith("lb ") and "=" in line)
                    required = ("frames", "scrolledScreens", "clockHz", "dropped", "workP99",
                                "intervalP99", "memoryPeak", "frameOffCPUP99Ms", "frameOffCPUTotalMs")
                    if (any(not math.isfinite(float(values[key])) for key in required)
                            or any(float(values[key]) <= 0 for key in ("frames", "scrolledScreens", "memoryPeak"))
                            or float(values["clockHz"]) != 120 or "failed" in values):
                        raise RuntimeError(f"Incomplete scroll trace in {log}")
            for label, binary, repo in builds[::1 if index % 2 == 0 else -1]:
                log = args.out / f"{index + 1}-{label}-{mode}-open.log"
                output = run(binary, repo, ["--chat-update-bench", "--suite", "open", "--opens", "4",
                                            "--timing-only"], log, mode, args.clamp_candidate_load and label == "candidate")
                opens = [line for line in output.splitlines() if line.startswith("chatupdate open=")]
                closed = [line for line in output.splitlines() if line.startswith("chatupdate closed=")]
                if (len(opens) != 4 or len(closed) != 4
                        or any(" stack=1 " not in line for line in closed)):
                    raise RuntimeError(f"Incomplete chat open trace in {log}")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--worker"]:
        burn(sys.argv[2])
    else:
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
        main()
