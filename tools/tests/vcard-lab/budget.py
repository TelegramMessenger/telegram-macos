import json
import math
from pathlib import Path
import statistics
import sys

COLD_LAUNCH_P95_NS = 50000000
FRESH_RATIO = 1.25
FRESH_ABSOLUTE_NS = 5000000
DISPLAYED_RATIO = 1.05


def percentile95(values):
    return sorted(values)[math.ceil(len(values) * .95) - 1]


def evaluate(report):
    failures = []
    comparisons = []
    if not isinstance(report, dict):
        return {'failures': ['Invalid report'], 'comparisons': []}
    if report.get('baseline_revision') != '8c4109ea0':
        failures.append('Wrong baseline revision')
    if report.get('native_only') is True or report.get('opening_only') is True:
        failures.append('Diagnostic run cannot establish signed acceptance')
    if report.get('contention_errors'):
        failures.append('Native contention errors were reported')
    for flag in ['sandbox_verified', 'recovery_verified', 'parser_crash_verified', 'fallback_verified', 'same_payload_rejected', 'unrelated_recovery_verified', 'contact_independent_of_recognition', 'contact_independent_of_pdf']:
        if report.get(flag) is not True:
            failures.append(flag + ' is not true')
    if report.get('displayed_budget_version') == 1 and report.get('displayed_sandbox_verified') is not True:
        failures.append('displayed_sandbox_verified is not true')
    launch = report.get('cold_launch_ns')
    if report.get('cold_launch_parity') is not True:
        failures.append('cold_launch_parity is not true')
    if not isinstance(launch, list) or len(launch) < 20 or any(type(v) not in [int, float] or not math.isfinite(v) or v <= 0 for v in launch):
        failures.append('invalid cold_launch_ns')
    else:
        launch_baseline = report.get('cold_launch_baseline_ns')
        baseline = statistics.median(launch_baseline) if isinstance(launch_baseline, list) and launch_baseline and all(type(v) in [int, float] and math.isfinite(v) and v > 0 for v in launch_baseline) else None
        for statistic, measure in [('cold_launch_median', statistics.median), ('cold_launch_p95', percentile95), ('cold_launch_max', max)]:
            value = measure(launch)
            budget = COLD_LAUNCH_P95_NS if statistic == 'cold_launch_p95' else None
            comparisons.append(dict(case='small', statistic=statistic, baseline_ns=baseline, isolated_ns=value, ratio=value / baseline if baseline else None, budget=budget, budget_kind='absolute_ns' if budget else None))
            if budget is not None and value > budget:
                failures.append(f'small: {statistic} {value / 1e6:.2f} ms exceeds {budget / 1e6:.0f} ms')
    cases = report.get('cases', [])
    if not isinstance(cases, list) or sorted(case.get('name', '') for case in cases if isinstance(case, dict)) != ['full', 'small']:
        return {'failures': failures + ['Missing or duplicate cases'], 'comparisons': comparisons}
    for case in cases:
        name = case['name']
        displayed = report.get('displayed_budget_version') == 1
        if case.get('parity') is not True:
            failures.append(name + ': parity failed')
        if case.get('preview_parity') is not True:
            failures.append(name + ': preview parity failed')
        for key in ['baseline_ns', 'isolated_ns', 'preview_ns', 'fresh_baseline_ns', 'fresh_isolated_ns']:
            values = case.get(key)
            if not isinstance(values, list) or len(values) < 50 or any(type(v) not in [int, float] or not math.isfinite(v) or v <= 0 for v in values):
                failures.append(name + ': invalid ' + key)
        cold = [case.get('cold_baseline_ns'), case.get('cold_isolated_ns'), case.get('cold_preview_ns')]
        if any(type(v) not in [int, float] or not math.isfinite(v) or v <= 0 for v in cold):
            failures.append(name + ': invalid cold samples')
            continue
        pairs = [('cold', cold[0], cold[1]), ('opening_cold', cold[0], cold[2])]
        if not any(f.startswith(name + ': invalid ') for f in failures):
            if len(case['baseline_ns']) != len(case['isolated_ns']) or len(case['baseline_ns']) != len(case['preview_ns']) or len(case['fresh_baseline_ns']) != len(case['fresh_isolated_ns']):
                failures.append(name + ': unequal sample counts')
                continue
            for statistic, measure in [('median', statistics.median), ('p95', percentile95)]:
                pairs.append((statistic, measure(case['baseline_ns']), measure(case['isolated_ns'])))
                pairs.append(('opening_' + statistic, measure(case['baseline_ns']), measure(case['preview_ns'])))
                pairs.append(('fresh_' + statistic, measure(case['fresh_baseline_ns']), measure(case['fresh_isolated_ns'])))
        for statistic, baseline, isolated in pairs:
            ratio = isolated / baseline
            fresh = statistic.startswith('fresh_')
            budget = FRESH_RATIO if fresh else None
            comparisons.append(dict(case=name, statistic=statistic, baseline_ns=baseline, isolated_ns=isolated, ratio=ratio, budget=budget, absolute_budget_ns=FRESH_ABSOLUTE_NS if fresh else None))
            if fresh and ratio > FRESH_RATIO and isolated >= FRESH_ABSOLUTE_NS:
                failures.append(f'{name}: {statistic} {ratio:.4f}x exceeds {FRESH_RATIO:.2f}x and {isolated / 1e6:.2f} ms is not under {FRESH_ABSOLUTE_NS / 1e6:.0f} ms')
        if displayed:
            for prefix in ['displayed', 'recognition']:
                if case.get(prefix + '_complete') is not True:
                    failures.append(f'{name}: {prefix} contact was incomplete at opening')
                if prefix == 'recognition' and case.get('recognition_busy') is not True:
                    failures.append(name + ': recognition was not active throughout opening')
                samples = [case.get(prefix + suffix) for suffix in ['_baseline_ns', '_isolated_ns', '_dwell_ns']]
                if any(not isinstance(values, list) or len(values) < 51 or any(type(v) not in [int, float] or not math.isfinite(v) or v <= 0 for v in values) for values in samples):
                    failures.append(f'{name}: invalid {prefix} samples')
                    continue
                if len({len(values) for values in samples}) != 1 or min(samples[2]) < 300000000:
                    failures.append(f'{name}: invalid {prefix} dwell or sample counts')
                    continue
                for statistic, measure in [('cold', lambda v: v[0]), ('median', statistics.median), ('p95', percentile95)]:
                    baseline, isolated = measure(samples[0]), measure(samples[1])
                    ratio = isolated / baseline
                    comparisons.append(dict(case=name, statistic=prefix + '_' + statistic, baseline_ns=baseline, isolated_ns=isolated, ratio=ratio, budget=DISPLAYED_RATIO))
                    if ratio > DISPLAYED_RATIO:
                        failures.append(f'{name}: {prefix}_{statistic} {ratio:.4f}x exceeds {DISPLAYED_RATIO:.2f}x')
    return dict(failures=failures, comparisons=comparisons)


def main():
    if len(sys.argv) != 2:
        return 2
    path = Path(sys.argv[1])
    try:
        report = json.loads(path.read_text())
        result = evaluate(report)
        if not isinstance(report, dict) or report.get('displayed_budget_version') != 1:
            result['failures'].append('Missing displayed-row acceptance measurements')
    except (OSError, ValueError, TypeError, KeyError) as error:
        result = dict(failures=[str(error)], comparisons=[])
    path.with_name('budget.json').write_text(json.dumps(result, indent=2, allow_nan=False) + '\n')
    print(json.dumps(result, indent=2, allow_nan=False))
    return int(bool(result['failures']))


if __name__ == '__main__':
    sys.exit(main())
