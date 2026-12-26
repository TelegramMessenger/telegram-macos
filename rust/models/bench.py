import statistics
import subprocess
import sys
from pathlib import Path

program, data = sys.argv[1], Path(sys.argv[2])
runs = int(sys.argv[3]) if len(sys.argv) > 3 else 5
cpu = next((line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name")), "?")
print("cpu:", cpu)
print("%-22s %9s %9s %12s %12s" % ("file", "median ms", "worst ms", "peak MB", "peak-input MB"))
for path in sorted(data.iterdir()):
    fmt = path.suffix[1:]
    if len(sys.argv) > 4 and fmt not in sys.argv[4].split(","):
        continue
    rows = []
    for _ in range(runs):
        fields = subprocess.run([program, "bench", fmt, str(path)], capture_output=True, text=True, check=True).stdout.split()
        rows.append(dict(zip(fields[0::2], map(float, fields[1::2]))))
    times = [row["ms"] for row in rows]
    peak = max(row["peak_kb"] for row in rows) / 1024
    before = rows[0]["rss_before_kb"] / 1024
    print("%-22s %9.0f %9.0f %12.0f %12.0f   (%d vertices, %d triangles)" % (path.name, statistics.median(times), max(times), peak, peak - before, rows[0]["vertices"], rows[0]["triangles"]))
