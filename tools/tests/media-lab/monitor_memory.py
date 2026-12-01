import json
import os
from pathlib import Path
import subprocess
import sys
import time

LIMIT_KIB = 512 * 1024


def helper_memory(rows, prefix):
    result = {}
    for row in rows.splitlines():
        fields = row.strip().split(None, 2)
        if len(fields) == 3 and fields[2].startswith(prefix):
            try:
                result[int(fields[0])] = int(fields[1])
            except ValueError:
                pass
    return result


def accepts(peaks):
    return bool(peaks) and all(0 < value <= LIMIT_KIB for value in peaks.values())


def record_sample(cases, name, current):
    case = cases.setdefault(name, dict(samples=0, peak_combined_rss_kib=0, processes_at_peak={}))
    case['samples'] += 1
    combined = sum(current.values())
    if combined > case['peak_combined_rss_kib']:
        case['peak_combined_rss_kib'] = combined
        case['processes_at_peak'] = dict(current)


def main():
    if len(sys.argv) < 4:
        raise SystemExit('Usage: monitor_memory.py REPORT EXECUTABLE ARGUMENTS...')
    report = Path(sys.argv[1])
    executable = Path(sys.argv[2]).resolve()
    prefix = str(executable.parents[1] / 'XPCServices') + '/'
    case_file = report.with_suffix('.case')
    case_file.write_text('startup')
    process = subprocess.Popen(sys.argv[2:], env=dict(os.environ, MEDIA_LAB_MEMORY_CASE_FILE=str(case_file)))
    peaks = {}
    cases = {}
    peak_case = 'startup'
    peak_combined = 0
    samples = 0
    while process.poll() is None:
        previous_case = case_file.read_text().strip()
        output = subprocess.run(['ps', '-ww', '-axo', 'pid=,rss=,comm='], capture_output=True, text=True, check=True).stdout
        current = helper_memory(output, prefix)
        if current:
            samples += 1
            name = case_file.read_text().strip()
            if name != previous_case:
                name = 'transition: ' + previous_case + ' -> ' + name
            record_sample(cases, name, current)
            if sum(current.values()) > peak_combined:
                peak_case = name
            peak_combined = max(peak_combined, sum(current.values()))
            for pid, rss in current.items():
                peaks[pid] = max(peaks.get(pid, 0), rss)
        time.sleep(0.05)
    passed = accepts(peaks) and peak_combined <= LIMIT_KIB
    report.write_text(json.dumps(dict(passed=passed, combined_limit_kib=LIMIT_KIB, peak_combined_rss_kib=peak_combined, peak_case=peak_case, cases=cases, peak_rss_kib=peaks, samples=samples, interval_ms=50), indent=2) + '\n')
    return process.returncode if process.returncode else (0 if passed else 1)


if __name__ == '__main__':
    raise SystemExit(main())
