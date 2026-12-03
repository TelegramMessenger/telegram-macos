import argparse
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import re
import subprocess


SCENES = {}


def run(binary, arguments, environment, log):
    with log.open("w") as output:
        try:
            result = subprocess.run(
                [str(binary), *arguments], env=environment,
                stdout=output, stderr=subprocess.STDOUT, timeout=180,
            )
        except subprocess.TimeoutExpired:
            output.write("\nTimed out waiting for screen-lab\n")
            return False
    return result.returncode == 0


def capture(binary, directory, environment, case):
    scene, variant, dark = case
    appearance = "night" if dark else "day"
    output = directory / f"{scene}-{variant}-{appearance}"
    output.mkdir(exist_ok=True)
    log = output / "result.log"
    if dark:
        environment = dict(environment, SCREENLAB_DARK="1")
    captured = run(binary, ["--shot", scene, variant, str(output)], environment, log)
    report = log.read_text(errors="replace")
    comparison = rf"^shot {scene}/{variant} {appearance}: 0 px over 2/255, max delta [0-2]$"
    passed = captured and re.search(comparison, report, re.MULTILINE) is not None
    return passed, output


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--offscreen", action="store_true")
    args = parser.parse_args()
    binary = args.binary.resolve()
    args.out.mkdir(parents=True, exist_ok=True)
    environment = dict(os.environ)
    environment.pop("SCREENLAB_DARK", None)
    if args.offscreen:
        environment["SCREENLAB_OFFSCREEN"] = "1"

    flows = True
    for feature in ("header", "link", "stories", "gallery", "passcode", "player"):
        flow_log = args.out / f"{feature}-checks.log"
        passed = run(binary, [f"--navigation-{feature}-checks"], environment, flow_log)
        print(f"{'PASS' if passed else 'FAIL'} {flow_log}", flush=True)
        flows = flows and passed
    cases = [
        (scene, variant, dark)
        for scene, variants in SCENES.items()
        for variant in variants
        for dark in (False, True)
    ]
    captures_passed = 0
    with ThreadPoolExecutor(max_workers=3 if args.offscreen else 1) as executor:
        results = executor.map(lambda case: capture(binary, args.out, environment, case), cases)
        for passed, output in results:
            captures_passed += passed
            print(f"{'PASS' if passed else 'FAIL'} {output}", flush=True)
    print(f"{captures_passed}/{len(cases)} capture pairs passed")
    return 0 if flows and captures_passed == len(cases) else 1


if __name__ == "__main__":
    raise SystemExit(main())
