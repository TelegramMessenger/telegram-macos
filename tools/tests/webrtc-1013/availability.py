import json
import shlex
import subprocess
import sys

build = sys.argv[1]
entries = [entry for entry in json.load(open(build + "/compile_commands.json")) if entry["file"].endswith((".mm", ".m"))]
failures = []
for entry in entries:
    arguments = shlex.split(entry["command"])
    command = []
    skip = False
    for argument in arguments:
        if skip:
            skip = False
            continue
        if argument == "-o":
            skip = True
            continue
        if argument in ("-w", "-c"):
            continue
        command.append(argument)
    command += ["-fsyntax-only", "-Wno-everything", "-Werror=unguarded-availability", "-Werror=unguarded-availability-new"]
    result = subprocess.run(command, cwd=entry["directory"], capture_output=True, text=True)
    if result.returncode != 0:
        failures.append((entry["file"], [line for line in result.stderr.splitlines() if "error:" in line][:5]))
print(f"{len(entries)} Objective-C sources checked against macOS 10.13, {len(failures)} use newer API unguarded")
for name, lines in failures:
    print(name)
    for line in lines:
        print("   ", line)
sys.exit(1 if failures or not entries else 0)
