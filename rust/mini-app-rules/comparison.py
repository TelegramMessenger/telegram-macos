import subprocess


def run(program, lines):
    done = []
    at = 0
    while at < len(lines):
        remaining = len(lines) - at
        result = subprocess.run([program], input="".join(line + "\n" for line in lines[at:]), capture_output=True, text=True)
        output = result.stdout.split("\n")[:-1]
        if result.returncode == 0 and result.stdout and not result.stdout.endswith("\n"):
            raise SystemExit(f"{program}: incomplete last reply")
        if len(output) > remaining or (result.returncode == 0 and len(output) != remaining):
            raise SystemExit(f"{program}: expected {remaining} replies, got {len(output)}")
        if result.returncode != 0 and len(output) == remaining:
            raise SystemExit(f"{program}: exit {result.returncode} after all {remaining} replies")
        done.extend(output)
        at += len(output)
        if at < len(lines):
            done.append(f"crash {result.returncode} {' '.join(result.stderr.split())[:300]}")
            at += 1
    return done
