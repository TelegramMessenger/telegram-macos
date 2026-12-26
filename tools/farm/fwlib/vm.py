"""The Linux and Windows machines on the Studio: one folder per lane, deleted at the end."""
import subprocess

from .host import HOME, STATE, Failure, remove, run, say, turn

MACHINES = {"linux": ("tglinux", "dev", 2322, "key"), "windows": ("tgwin", "tester", 2222, "tester")}


def options(machine):
    folder, _, _, key = MACHINES[machine]
    base = HOME / "vms" / folder
    if not (base / key).exists():
        raise Failure(f"the {machine} machine is on the Studio only")
    return ["-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes", "-o", "ConnectTimeout=20", "-o", "ControlMaster=no", "-o", "ControlPath=none",
            "-o", f"UserKnownHostsFile={base}/known_hosts", "-i", str(base / key)]


def ssh(machine, command):
    _, user, port, _ = MACHINES[machine]
    return ["ssh", *options(machine), "-p", str(port), f"{user}@127.0.0.1", command]


SESSION = ("SSH_CLIENT", "SSH_CONNECTION", "SSH_TTY", "XDG_SESSION_ID")


def inside(machine, lane, command):
    """SwiftPM compiles every manifest again when a variable differs from the last run, and these differ in every session."""
    if machine == "linux":
        return f"unset {' '.join(SESSION)}; mkdir -p ~/fw/{lane} && cd ~/fw/{lane} && {{ {command}\n}}"
    return "".join(f'set "{name}=" & ' for name in SESSION) + f"(if not exist C:\\fw\\{lane} mkdir C:\\fw\\{lane}) & cd /d C:\\fw\\{lane} && {command}"


def command(slot, arguments):
    put = arguments[:1] == ["put"]
    rest = arguments[1:] if put else arguments
    if len(rest) < 2 or rest[0] not in MACHINES:
        raise Failure("usage: fw vm linux|windows [--build] <command>, fw vm put linux|windows <file>...")
    machine, rest, lane = rest[0], rest[1:], slot.lease["lane"]
    with open(slot.root / "vm", "a") as used:
        used.write(machine + "\n")
    if put:
        run(*ssh(machine, inside(machine, lane, "echo ok")), timeout=60)
        _, user, port, _ = MACHINES[machine]
        place = f"fw/{lane}/" if machine == "linux" else f"C:/fw/{lane}/"
        code = subprocess.run(["scp", "-q", "-r", *options(machine), "-P", str(port), *rest, f"{user}@127.0.0.1:{place}"]).returncode
    elif rest[0] == "--build":
        with turn(f"vm-{machine}", 2 if machine == "linux" else 1) as place:
            code = subprocess.run(ssh(machine, inside(machine, lane, " ".join(rest[1:]))), stdin=subprocess.DEVNULL, pass_fds=(place,)).returncode
    else:
        code = subprocess.run(ssh(machine, inside(machine, lane, " ".join(rest))), stdin=subprocess.DEVNULL).returncode
    raise SystemExit(code)


CLEAN = {
    "linux": 'd="$HOME/fw/{lane}"; for p in /proc/[0-9]*; do case "$(readlink $p/cwd 2>/dev/null)/" in "$d"/*) kill -9 "${{p#/proc/}}";; esac; done; '
             'rm -rf -- "$d"; test ! -e "$d"',
    "windows": "powershell -NoProfile -Command \"Get-Process | Where-Object {{ $_.Path -like 'C:\\fw\\{lane}\\*' }} | Stop-Process -Force; "
               "Start-Sleep -Milliseconds 300; if (Test-Path 'C:\\fw\\{lane}') {{ Remove-Item -Recurse -Force 'C:\\fw\\{lane}' }}; "
               "if (Test-Path 'C:\\fw\\{lane}') {{ exit 1 }}\"",
}


def end(slot, lane):
    """A machine that doesn't answer never holds up the slot: its folder is noted and deleted by a later `fw`."""
    used = slot.root / "vm"
    if used.exists():
        for machine in sorted(set(used.read_text().split()) & set(MACHINES)):
            (STATE / f"vm.{machine}.{lane}").touch()
        remove(used)
    sweep()


def sweep():
    for note in sorted(STATE.glob("vm.*.*")):
        _, machine, lane = note.name.split(".", 2)
        try:
            done = run(*ssh(machine, CLEAN[machine].format(lane=lane)), check=False, timeout=180)
        except (Failure, subprocess.TimeoutExpired) as problem:
            say(f"{machine} machine: {problem}")
            continue
        if done.returncode == 0:
            remove(note)
        else:
            say(f"{machine} machine: the folder of {lane} is still there, tried again later: {done.stderr.strip()[-200:]}")
