import json
import math
from pathlib import Path
import statistics
import sys

REQUIRED_CASES = {"wallpaper-svg-pattern", "wallpaper-svg-metadata", "wallpaper-disguised-pdf", "avatar-large-png-file-picker", "sticker-disguised-pdf", "svg-file-preview", "avatar-png-file-picker", "mini-app-pdf-story", "pdf-thumbnail", "rtf-import", "rtfd-import", "rtfd-large-attachment", "html-import", "vision-text-qr", "vision-text-qr-6k", "pdf-portrait-thumbnail", "pdf-natural-paste", "markdown-pdf-data-image", "markdown-import", "rtfd-disguised-pdf-preview", "vcard-parse", "phone-format-distinct", "passport-image", "svg-natural-import", "rtfd-svg-preservation", "avatar-pdf-file-paste", "favicon-pdf", "avatar-pdf-file-picker", "wallet-pdf-icon", "svg-chat-paste"}
BUDGET = 1.10
REQUIRED_CASES.update({"settings-bot-pdf-icon", "settings-bot-svg-icon", "share-pdf-document", "share-png-image"})
REQUIRED_CASES.update({"secret-chat-pdf-artwork", "dock-pdf-preview", "dock-pdf-selection", "dock-icns-preview"})
REQUIRED_CASES.update({"secret-chat-scaled-pdf-photo", "scaled-png-photo"})
GATED_CASES = {"received-pdf-preview", "received-pdf-portrait-preview", "secret-chat-scaled-pdf-photo", "vision-text-qr", "vision-text-qr-6k"}
REQUIRED_CASES.update(GATED_CASES)
MINIMUM_SAMPLES = 30


def evaluate(report):
    failures = []
    informational = []
    comparisons = []
    if not isinstance(report, dict):
        return {"failures": ["Report must be an object"], "comparisons": [], "informational": []}
    if report.get("baseline_revision") != "8c4109ea0":
        failures.append("Baseline revision is not 8c4109ea0")
    for evidence in ["sandbox_verified", "recovery_verified"]:
        if report.get(evidence) is not True:
            failures.append(evidence + " is not true")
    cases = report.get("cases")
    if not isinstance(cases, list):
        cases = []
    names = [case.get("name") for case in cases if isinstance(case, dict)]
    if any(names.count(name) != 1 for name in GATED_CASES):
        failures.append("Required slice cases are missing or duplicated")
    for case in cases:
        if not isinstance(case, dict):
            informational.append("Invalid informational case object")
            continue
        name = case.get("name", "unnamed")
        gated = name in GATED_CASES
        findings = failures if gated else informational
        if case.get("parity") is not True:
            findings.append(str(name) + ": output parity failed")
        first = "first_after_prewarm" if gated else "cold"
        if gated and case.get("prewarm_verified") is not True:
            findings.append(str(name) + ": prewarm_verified is not true")
        cold = [case.get(first + "_baseline_ns"), case.get(first + "_isolated_ns")]
        if any(type(value) not in [int, float] or not math.isfinite(value) or value <= 0 for value in cold):
            findings.append(str(name) + ": invalid " + first + " measurements")
        else:
            ratio = cold[1] / cold[0]
            comparisons.append({"case": name, "statistic": first, "baseline_ns": cold[0], "isolated_ns": cold[1], "ratio": ratio, "budget": BUDGET if gated else None, "gated": gated})
            if ratio > BUDGET:
                findings.append(f"{name}: {first} {ratio:.4f}x exceeds {BUDGET:.2f}x")
        samples = []
        for key in ["baseline_ns", "isolated_ns"]:
            values = case.get(key)
            if not isinstance(values, list) or len(values) < MINIMUM_SAMPLES or any(type(value) not in [int, float] or not math.isfinite(value) or value <= 0 for value in values):
                findings.append(str(name) + ": invalid " + key)
                break
            samples.append(values)
        if len(samples) != 2:
            continue
        if len(samples[0]) != len(samples[1]):
            findings.append(str(name) + ": unequal sample counts")
            continue
        for statistic, calculate in [("median", statistics.median), ("p95", lambda values: sorted(values)[math.ceil(len(values) * 0.95) - 1])]:
            baseline = calculate(samples[0])
            isolated = calculate(samples[1])
            ratio = isolated / baseline
            comparisons.append({"case": name, "statistic": statistic, "baseline_ns": baseline, "isolated_ns": isolated, "ratio": ratio, "budget": BUDGET if gated else None, "gated": gated})
            if ratio > BUDGET:
                findings.append(f"{name}: {statistic} {ratio:.4f}x exceeds {BUDGET:.2f}x")
    return {"failures": failures, "comparisons": comparisons, "informational": informational}


def main():
    if len(sys.argv) != 2:
        print("Usage: budget.py METRICS_JSON", file=sys.stderr)
        return 2
    path = Path(sys.argv[1])
    try:
        result = evaluate(json.loads(path.read_text()))
    except (OSError, ValueError, TypeError) as error:
        result = {"failures": [str(error)], "comparisons": []}
    output = json.dumps(result, indent=2, allow_nan=False)
    print(output)
    path.with_name("budget.json").write_text(output + "\n")
    return int(bool(result["failures"]))


if __name__ == "__main__":
    sys.exit(main())
