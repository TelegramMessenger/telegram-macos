import subprocess
from pathlib import Path


def replies(cases, swift, example):
    if not cases:
        raise SystemExit("expected at least one case")
    data = "".join(line + "\n" for line in cases).encode()

    def run(name, command):
        output = subprocess.check_output(command, cwd=Path(__file__).resolve().parent, input=data)
        if not output.endswith(b"\n"):
            raise SystemExit(f"{name}: missing or incomplete last reply")
        lines = output.decode().replace("\r\n", "\n").split("\n")[:-1]
        if len(lines) != len(cases):
            raise SystemExit(f"{name}: expected {len(cases)} replies, got {len(lines)}")
        return lines

    return run("Swift", [swift]), run("Rust", ["cargo", "run", "--quiet", "--release", "--example", example])
