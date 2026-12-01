import json
import os
from pathlib import Path
import subprocess
import sys
import time


def capture(host, output, stall_seconds=0, sampler=Path("/usr/bin/sample")):
    output = Path(output)
    pid_file = output / "ocr-diagnostic-pid"
    pid_file.unlink(missing_ok=True)
    report = {"informational": True, "separate_postacceptance_process": True, "sample_attempted": False}
    with (output / "ocr-diagnostic.log").open("w") as log:
        started = time.monotonic_ns()
        process = subprocess.Popen([str(host), str(output)], stdout=log, stderr=subprocess.STDOUT, env=dict(os.environ, DOCS_LAB_OCR_DIAGNOSTIC="1"))
        deadline = time.monotonic() + 130
        sample_after = time.monotonic() + stall_seconds
        while process.poll() is None and time.monotonic() < deadline:
            if time.monotonic() >= sample_after:
                try:
                    pid = int(pid_file.read_text())
                    if pid > 0 and process.poll() is None:
                        report["sample_attempted"] = True
                        report["helper_pid"] = pid
                        report["sample_started_ns"] = time.monotonic_ns() - started
                        sampled = subprocess.run([str(sampler), str(pid), "1", "1", "-file", str(output / "ocr-diagnostic-sample.txt")], stdout=log, stderr=subprocess.STDOUT, timeout=5)
                        report["sample_exit"] = sampled.returncode
                        break
                except FileNotFoundError:
                    if report["sample_attempted"]:
                        report["sample_error"] = "Sampler unavailable"
                        break
                except (OSError, ValueError, subprocess.TimeoutExpired) as error:
                    report["sample_error"] = str(error)
                    break
            try:
                process.wait(timeout=0.02)
            except subprocess.TimeoutExpired:
                pass
        try:
            process.wait(timeout=max(0, deadline - time.monotonic()))
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
            report["host_timeout"] = True
    report["host_exit"] = process.returncode
    (output / "ocr-diagnostic-capture.json").write_text(json.dumps(report, indent=2) + "\n")
    return process.returncode


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print("Usage: cold-ocr.py HOST OUTPUT_DIRECTORY", file=sys.stderr)
        sys.exit(2)
    sys.exit(capture(Path(sys.argv[1]), Path(sys.argv[2])))
