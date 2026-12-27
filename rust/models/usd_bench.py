import resource
import statistics
import subprocess
import sys
from pathlib import Path

program, data = sys.argv[1], Path(sys.argv[2])
runs = int(sys.argv[3]) if len(sys.argv) > 3 else 5
cpu = next((line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name")), "?")
print("cpu:", cpu)
print("%-16s %9s %9s %9s %12s %12s" % ("file", "median ms", "worst ms", "cpu s", "peak MB", "peak-input MB"))
for path in sorted(data.iterdir()):
    rows, cpus = [], []
    for _ in range(runs):
        before = resource.getrusage(resource.RUSAGE_CHILDREN)
        fields = subprocess.run([program, "bench", path.suffix[1:], str(path)], capture_output=True, text=True, check=True).stdout.split()
        after = resource.getrusage(resource.RUSAGE_CHILDREN)
        cpus.append(after.ru_utime + after.ru_stime - before.ru_utime - before.ru_stime)
        if "error" in fields:
            rows = None
            break
        rows.append(dict(zip(fields[0::2], map(float, fields[1::2]))))
    if rows is None:
        print("%-16s refused: %s" % (path.name, fields[-1]), flush=True)
        continue
    times = [row["ms"] for row in rows]
    peak = max(row["peak_kb"] for row in rows) / 1024
    base = rows[0]["rss_before_kb"] / 1024
    print("%-16s %9.0f %9.0f %9.2f %12.0f %12.0f   (%d vertices, %d triangles)" % (path.name, statistics.median(times), max(times), statistics.median(cpus), peak, peak - base, rows[0]["vertices"], rows[0]["triangles"]), flush=True)
