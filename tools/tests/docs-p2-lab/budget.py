import json
import math
from pathlib import Path
import statistics
import sys

MEDIAN_SLACK_MS = 2.0
P95_SLACK_MS = 5.0
FIRST_USE_MS = 16.0
LIMITS = 'Isolated median <= baseline + 2ms, p95 <= baseline + 5ms, first use after prewarm <= 16ms; main heartbeat <=20ms'
REQUIRED = {'rtf-small', 'rtf-document', 'rtfd-document', 'markdown-document', 'markdown-prepared', 'svg-favicon'}


def summary(values):
    warm = sorted(values[1:])
    return {'first': values[0], 'median': statistics.median(warm), 'p95': warm[math.ceil(len(warm) * .95) - 1]}


def failures(result):
    failed = []
    cases = result.get('cases', [])
    if {case.get('name') for case in cases} != REQUIRED or len(cases) != len(REQUIRED):
        failed.append('Missing or duplicated workload')
    for case in cases:
        baseline, isolated = case.get('baseline_ms', []), case.get('isolated_ms', [])
        if len(baseline) != 31 or len(isolated) != 31 or any(not isinstance(x, (int, float)) or not math.isfinite(x) or x <= 0 for x in baseline + isolated):
            failed.append(str(case.get('name')) + ': invalid measurements')
            continue
        if case.get('equivalent') is not True:
            failed.append(case['name'] + ': output mismatch')
        a, b = summary(baseline), summary(isolated)
        if b['first'] > FIRST_USE_MS:
            failed.append(f"{case['name']}: first use after prewarm {b['first']:.4f}ms exceeds {FIRST_USE_MS:.0f}ms")
        if b['median'] > a['median'] + MEDIAN_SLACK_MS:
            failed.append(f"{case['name']}: median {b['median']:.4f}ms exceeds baseline {a['median']:.4f}ms + {MEDIAN_SLACK_MS:.0f}ms")
        if b['p95'] > a['p95'] + P95_SLACK_MS:
            failed.append(f"{case['name']}: p95 {b['p95']:.4f}ms exceeds baseline {a['p95']:.4f}ms + {P95_SLACK_MS:.0f}ms")
    for key in ['recovery', 'terminal_replay', 'formula_pixels', 'formula_presentation', 'svg_favicon', 'lockdown_markdown', 'assistant_links', 'svg_document', 'paginated_preview']:
        if result.get(key) is not True:
            failed.append(key + ': failed')
    gap = result.get('main_max_gap_ms')
    if not isinstance(gap, (int, float)) or not math.isfinite(gap) or gap > 20:
        failed.append('Main run loop exceeded 20ms heartbeat budget')
    return failed


def report(result):
    failed = failures(result)
    cases = {}
    for case in result.get('cases', []):
        if len(case.get('baseline_ms', [])) != 31 or len(case.get('isolated_ms', [])) != 31:
            continue
        a, b = summary(case['baseline_ms']), summary(case['isolated_ms'])
        cases[case['name']] = {'baseline_ms': a, 'isolated_ms': b, 'ratio': {metric: (b[metric] / a[metric] if a[metric] > 0 else None) for metric in a}, 'delta_ms': {metric: b[metric] - a[metric] for metric in a}}
    return {'passed': not failed, 'failures': failed, 'limits': LIMITS, 'cases': cases}


if __name__ == '__main__':
    path = Path(sys.argv[1])
    result = json.loads(path.read_text())
    output = report(result)
    path.with_name('budget.json').write_text(json.dumps(output, indent=2) + '\n')
    print(json.dumps(output, indent=2))
    raise SystemExit(0 if output['passed'] else 1)
