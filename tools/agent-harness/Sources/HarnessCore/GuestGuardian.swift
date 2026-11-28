import Foundation

public enum GuestGuardian {
    public static let reservedPortLimit: UInt32 = 1023
    public static let modes: Set<String> = ["snapshot", "restore", "window", "clean", "live", "sweep", "thaw", "kill", "block_gateway", "unblock_gateway"]
    public static let controlModes: Set<String> = ["window", "clean", "live", "sweep", "thaw", "kill", "block_gateway", "unblock_gateway"]
    public static let blockedMarker = "/var/lib/harness-guardian/gateway-blocked"
    public static let gatewayStaysOff = "guardian: the gateway stays off"

    public static func jobParams(mode: String, input: Data?) -> [String: Any] {
        guard let input else {
            return [:]
        }
        if controlModes.contains(mode) {
            return ((try? JSONSerialization.jsonObject(with: input)) as? [String: Any]) ?? [:]
        }
        return ["input": input.base64EncodedString()]
    }

    public static let transport = #"""
import http.client
import socket

VSOCK_HOST = 2
VSOCK_PORT = 8080


class Privileged(http.client.HTTPConnection):
    def __init__(self, timeout):
        super().__init__("dictator", timeout=timeout)

    def connect(self):
        sock = socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM)
        for port in range(1023, 511, -1):
            try:
                sock.bind((socket.VMADDR_CID_ANY, port))
                break
            except OSError:
                continue
        else:
            sock.close()
            raise OSError("no reserved vsock port is free")
        sock.settimeout(self.timeout)
        sock.connect((VSOCK_HOST, VSOCK_PORT))
        self.sock = sock


def privileged(method, path, body=None, timeout=40):
    connection = Privileged(timeout)
    try:
        headers = {"Content-Type": "application/json"} if body is not None else {}
        connection.request(method, path, body=body, headers=headers)
        response = connection.getresponse()
        return response.status, response.read()
    finally:
        connection.close()
"""#

    public static let taint = #"""
import os

ROOT_CGROUP = os.environ.get("HARNESS_TAINT_CGROUP", "/sys/fs/cgroup/harness-taint")
AMBIGUOUS = "ambiguous"


def agent_uid():
    try:
        import pwd
        return pwd.getpwnam(os.environ.get("HARNESS_AGENT_USER", "hermes")).pw_uid
    except (ImportError, KeyError):
        return -1


HERMES = agent_uid()


def uids(pid):
    try:
        with open("/proc/%d/status" % pid) as handle:
            for line in handle:
                if line.startswith("Uid:"):
                    return set(int(value) for value in line.split()[1:5])
    except (OSError, ValueError):
        return None
    return None


def is_agent(pid):
    found = uids(pid)
    return found is not None and HERMES in found


def taint_window(pid):
    try:
        with open("/proc/%d/cgroup" % pid) as handle:
            for line in handle:
                path = line.strip().split(":", 2)[-1]
                if path.startswith("/harness-taint/"):
                    name = path.split("/")[2]
                    if name == AMBIGUOUS:
                        return AMBIGUOUS
                    return name.split("-")[0][1:] or None
    except OSError:
        return None
    return None


def comm(pid):
    try:
        with open("/proc/%d/comm" % pid) as handle:
            return handle.read().strip()
    except OSError:
        return ""


def argv_of(pid):
    try:
        with open("/proc/%d/cmdline" % pid, "rb") as handle:
            return [part.decode(errors="replace") for part in handle.read().split(b"\0") if part]
    except OSError:
        return []


def exe_of(pid):
    try:
        return os.readlink("/proc/%d/exe" % pid)
    except OSError:
        return ""


def parent_of(pid):
    try:
        with open("/proc/%d/stat" % pid) as handle:
            return int(handle.read().rsplit(")", 1)[1].split()[1])
    except (OSError, ValueError, IndexError):
        return 0


GIT_READS = ("fetch", "clone", "pull", "ls-remote")
GIT_HELPERS = ("/usr/lib/git-core/git-remote-https", "/usr/lib/git-core/git-remote-http")
GIT_BINARIES = ("/usr/bin/git", "/usr/lib/git-core/git")


def git_subcommand(argv):
    index = 1
    while index < len(argv):
        part = argv[index]
        if part in ("-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path", "--config-env") and index + 1 < len(argv):
            index += 2
            continue
        if part.startswith("-"):
            index += 1
            continue
        return part
    return ""


def git_fetch_only(pid):
    if exe_of(pid) not in GIT_HELPERS:
        return False
    parent = parent_of(pid)
    if not parent or exe_of(parent) not in GIT_BINARIES:
        return False
    return git_subcommand(argv_of(parent)) in GIT_READS


def label(pid):
    parts = argv_of(pid)
    name = comm(pid) or "?"
    if parts:
        name = os.path.basename(parts[0]) or name
        rest = [part for part in parts[1:] if not part.startswith("-")]
        if rest:
            name += " " + os.path.basename(rest[0].split()[0] if rest[0].split() else rest[0])
    return "".join(character if character.isprintable() else "?" for character in name)[:80]
"""#

    public static let service = #"""
#!/usr/bin/env python3
import base64
import json
import os
import socket
import struct
import subprocess
import threading
import time

{{TRANSPORT}}
{{TAINT}}

STATE_DIR = os.environ.get("HARNESS_GUARDIAN_STATE", "/var/lib/harness-guardian")
SCRIPT = os.environ.get("HARNESS_GUARDIAN_SCRIPT", "/opt/harness-guardian/integrity.py")
HOME_DIR = os.environ.get("HARNESS_HOME", "/home/hermes")
STORE = os.path.join(STATE_DIR, "objects")
STATE = os.path.join(STATE_DIR, "windows.json")
BLOCKED = os.path.join(STATE_DIR, "gateway-blocked")
MODES = ("snapshot", "restore", "window", "clean", "live", "sweep", "thaw", "kill", "block_gateway", "unblock_gateway")
WINDOWS = {}
CLEAN = {"count": 0}
LOCK = threading.Lock()
GATEWAY = {"pid": 0, "at": 0.0}
MANAGERS = ("/usr/lib/systemd/systemd", "/lib/systemd/systemd")


def log(text):
    try:
        subprocess.run(["/usr/local/bin/harness-log"], input=("guardian: " + text).encode(), timeout=2)
    except Exception:
        pass


def boottime():
    clock = getattr(time, "CLOCK_BOOTTIME", None)
    return time.clock_gettime(clock) if clock is not None else time.monotonic()


def save():
    with open(STATE + ".tmp", "w") as handle:
        json.dump(WINDOWS, handle)
    os.replace(STATE + ".tmp", STATE)


def cgroup(window, suffix=""):
    if window == AMBIGUOUS:
        return os.path.join(ROOT_CGROUP, AMBIGUOUS)
    return os.path.join(ROOT_CGROUP, "w" + window + suffix)


FIRST_MOVES = set()


def move(pid, window, how="fork"):
    try:
        os.makedirs(cgroup(window), exist_ok=True)
        with open(os.path.join(cgroup(window), "cgroup.procs"), "w") as handle:
            handle.write(str(pid))
    except OSError:
        return False
    if window not in FIRST_MOVES:
        FIRST_MOVES.add(window)
        log("window %s: first program moved in (%s, pid %d, by %s)" % (window, label(pid), pid, how))
    return True


def open_windows():
    with LOCK:
        now = boottime()
        return [key for key, value in sorted(WINDOWS.items(), key=lambda item: item[1]["open"]) if value["open"] <= now and (value.get("close") is None or now <= value["close"] + 1)]


def start_of(pid):
    try:
        with open("/proc/%d/stat" % pid) as handle:
            return int(handle.read().rsplit(")", 1)[1].split()[19]) / os.sysconf("SC_CLK_TCK")
    except (OSError, ValueError, IndexError):
        return None


def window_for_start(start):
    with LOCK:
        for key, value in sorted(WINDOWS.items(), key=lambda item: -item[1]["open"]):
            if value["open"] - 0.5 <= start and (value.get("close") is None or start <= value["close"] + 1):
                return key
    return None


def gateway_pid(force=False):
    now = time.monotonic()
    if force or now - GATEWAY["at"] > 5:
        try:
            done = subprocess.run(["systemctl", "show", "-p", "MainPID", "--value", "--", "hermes-gateway.service"], capture_output=True, timeout=5)
            GATEWAY["pid"] = int(done.stdout.decode().strip() or 0)
        except (OSError, ValueError, subprocess.SubprocessError):
            GATEWAY["pid"] = 0
        GATEWAY["at"] = now
    return GATEWAY["pid"]


def is_manager(pid):
    return exe_of(pid) in MANAGERS and "--user" in argv_of(pid)


def in_gateway_cgroup(pid):
    try:
        with open("/proc/%d/cgroup" % pid) as handle:
            return "/hermes-gateway.service" in handle.read()
    except OSError:
        return False


def service_start(pid, parent):
    if parent <= 1 or is_manager(parent) or is_manager(pid):
        return True
    return pid == gateway_pid() or not in_gateway_cgroup(pid)


def target_for(window):
    with LOCK:
        clean = CLEAN["count"]
    return window if clean == 0 else AMBIGUOUS


def live_members():
    live = 0
    try:
        names = os.listdir(ROOT_CGROUP)
    except OSError:
        names = []
    for name in names:
        if not name.startswith("w") or name.endswith("-helpers"):
            continue
        try:
            with open(os.path.join(ROOT_CGROUP, name, "cgroup.procs")) as handle:
                live += sum(1 for line in handle if line.strip())
        except OSError:
            continue
    return live


def assign(pid, parent=0):
    inherited = taint_window(parent) if parent else None
    if inherited:
        move(pid, inherited)
        return
    parent = parent or parent_of(pid)
    if parent > 1 and is_manager(parent) and not is_manager(pid) and live_members() > 0:
        move(pid, AMBIGUOUS, "user manager")
        return
    if service_start(pid, parent):
        return
    windows = open_windows()
    if windows:
        move(pid, target_for(windows[-1]))


def connector():
    try:
        sock = socket.socket(socket.AF_NETLINK, socket.SOCK_DGRAM, 11)
        sock.bind((os.getpid(), 1))
        message = struct.pack("=IIIIHHI", 1, 1, 0, 0, 4, 0, 1)
        sock.send(struct.pack("=IHHII", 16 + len(message), 3, 0, 0, os.getpid()) + message)
    except OSError as error:
        log("the kernel's process events aren't available (%s); scanning every second instead" % error)
        return
    log("tracking the agent's new programs from the kernel's process events")
    while True:
        try:
            data = sock.recv(65536)
        except OSError:
            continue
        offset = 0
        while offset + 16 <= len(data):
            length = struct.unpack("=I", data[offset:offset + 4])[0]
            event = data[offset + 16 + 20:offset + length]
            offset += max(length, 16)
            if len(event) < 32:
                continue
            what = struct.unpack("=I", event[:4])[0]
            if what != 1:
                continue
            _, parent_tgid, child_pid, child_tgid = struct.unpack("=IIII", event[16:32])
            if child_pid != child_tgid or taint_window(child_tgid) or not is_agent(child_tgid):
                continue
            assign(child_tgid, parent_tgid)


def scanner():
    while True:
        time.sleep(1)
        with LOCK:
            active = bool(WINDOWS)
        if not active:
            continue
        for name in os.listdir("/proc"):
            if not name.isdigit():
                continue
            pid = int(name)
            if not is_agent(pid) or taint_window(pid) or not in_gateway_cgroup(pid) or pid == gateway_pid(force=parent_of(pid) <= 1):
                continue
            inherited = taint_window(parent_of(pid))
            if inherited:
                move(pid, inherited, "scan")
                continue
            start = start_of(pid)
            window = window_for_start(start) if start is not None else None
            if window:
                move(pid, target_for(window), "scan")
        with LOCK:
            now = boottime()
            for key in [key for key, value in WINDOWS.items() if value.get("close") is not None and now - value["close"] > 6 * 3600]:
                for suffix in ("-helpers", ""):
                    try:
                        os.rmdir(cgroup(key, suffix))
                    except OSError:
                        pass
                if not os.path.exists(cgroup(key)):
                    WINDOWS.pop(key, None)
            save()


def members(window, suffix=""):
    try:
        with open(os.path.join(cgroup(window, suffix), "cgroup.procs")) as handle:
            return [int(line) for line in handle if line.strip()]
    except (OSError, ValueError):
        return []


def is_helper(pid, configured, gateway):
    if pid == gateway:
        return True
    exe = exe_of(pid)
    argv = argv_of(pid)
    parent = parent_of(pid)
    if exe in MANAGERS and "--user" in argv:
        return True
    if exe in MANAGERS and argv == ["(sd-pam)"] and (parent <= 1 or is_manager(parent)):
        return True
    if exe.startswith("/usr/") and os.path.basename(exe) in ("dbus-daemon", "dbus-broker", "gpg-agent") and (parent <= 1 or is_manager(parent)):
        return True
    harness = [os.path.join(HOME_DIR, ".harness", name) for name in ("harness_widgets.py", "harness_mcp.py")]
    if exe.startswith("/usr/bin/python3") and len(argv) >= 2 and os.path.basename(argv[0]).startswith("python3") and argv[1] in harness and (parent == gateway or parent <= 1):
        return True
    if parent == gateway and any(argv == list(command) for command in configured):
        return True
    if parent == gateway and exe.startswith(os.path.join(HOME_DIR, ".hermes") + "/") and any("agent-browser" in part for part in argv[:3]):
        return True
    return False


def set_freeze(window, value):
    try:
        with open(os.path.join(cgroup(window), "cgroup.freeze"), "w") as handle:
            handle.write(value)
    except OSError:
        return False
    return True


def window_id(params):
    window = str(params.get("id", ""))
    return window if window.isalnum() else None


def job_window(params):
    window = window_id(params)
    if not window:
        return {"ok": False, "error": "bad window"}
    with LOCK:
        if params.get("open"):
            os.makedirs(cgroup(window), exist_ok=True)
            os.makedirs(cgroup(window, "-helpers"), exist_ok=True)
            WINDOWS.setdefault(window, {"open": boottime() - 2, "close": None})
        elif window in WINDOWS:
            WINDOWS[window]["close"] = boottime()
        save()
    log("window %s %s" % (window, "opened; its cgroup is %s" % cgroup(window) if params.get("open") else "closed"))
    return {"ok": True, "result": json.dumps({"window": window, "open": bool(params.get("open"))})}


def job_clean(params):
    try:
        count = max(0, int(params.get("count", 0)))
    except (TypeError, ValueError):
        return {"ok": False, "error": "bad count"}
    with LOCK:
        CLEAN["count"] = count
    return {"ok": True, "result": json.dumps({"count": count})}


def job_live(params):
    return {"ok": True, "result": json.dumps({"live": live_members()})}


def is_kernel_runner(pid):
    argv = argv_of(pid)
    return len(argv) >= 2 and os.path.basename(argv[0]).startswith("python") and os.path.basename(argv[1]) == "hermes_kernel_runner.py"


def stop_kernel_runners():
    stopped = 0
    try:
        names = os.listdir("/proc")
    except OSError:
        names = []
    for name in names:
        if not name.isdigit():
            continue
        pid = int(name)
        if is_agent(pid) and is_kernel_runner(pid):
            try:
                os.kill(pid, 15)
                stopped += 1
            except OSError:
                pass
    if stopped:
        log("stopped Hermes's code kernel (%d); it starts fresh on the next code run" % stopped)
    return stopped


def job_sweep(params):
    window = window_id(params)
    if not window:
        return {"ok": False, "error": "bad window"}
    gateway = gateway_pid()
    configured = [[str(part) for part in item] for item in params.get("helpers") or [] if isinstance(item, list) and item]
    stop_kernel_runners()
    with LOCK:
        clean = CLEAN["count"]
    adopted = []
    if clean == 0:
        for pid in members(AMBIGUOUS):
            if move(pid, window, "sweep"):
                adopted.append(pid)
    if adopted:
        log("window %s takes %d program(s) from the ambiguous cgroup for its sweep" % (window, len(adopted)))
    found = []
    for pid in members(window):
        if is_kernel_runner(pid):
            continue
        if is_helper(pid, configured, gateway):
            try:
                with open(os.path.join(cgroup(window, "-helpers"), "cgroup.procs"), "w") as handle:
                    handle.write(str(pid))
            except OSError:
                pass
        else:
            found.append({"pid": pid, "label": label(pid)})
    if found:
        log("paused %d program(s) left in window %s: %s" % (len(found), window, ", ".join(item["label"] for item in found[:8])))
    if found and set_freeze(window, "1"):
        for _ in range(20):
            try:
                with open(os.path.join(cgroup(window), "cgroup.events")) as handle:
                    if "frozen 1" in handle.read():
                        break
            except OSError:
                break
            time.sleep(0.05)
    return {"ok": True, "result": json.dumps({"programs": found})}


def job_thaw(params):
    window = window_id(params)
    thawed = bool(window) and set_freeze(window, "0")
    log("window %s's programs run on, still tainted" % window if thawed else "couldn't thaw window %s" % window)
    return {"ok": thawed, "result": "{}"}


def job_kill(params):
    window = window_id(params)
    if not window:
        return {"ok": False, "error": "bad window"}
    try:
        with open(os.path.join(cgroup(window), "cgroup.kill"), "w") as handle:
            handle.write("1")
    except OSError:
        for pid in members(window):
            try:
                os.kill(pid, 9)
            except OSError:
                pass
    set_freeze(window, "0")
    log("stopped the programs in window %s" % window)
    return {"ok": True, "result": "{}"}


def job_block(params):
    with open(BLOCKED, "w") as handle:
        handle.write("the Hermes install changed after the agent read others' messages\n")
    log("the Hermes install changed after the agent read others' messages; the gateway won't start until the agent is updated or reinstalled from Dictator")
    return {"ok": True, "result": "{}"}


def job_unblock(params):
    try:
        os.unlink(BLOCKED)
        log("the agent was updated or reinstalled; the gateway may start again")
    except OSError:
        pass
    for command in (["systemctl", "reset-failed", "hermes-gateway.service"], ["systemctl", "start", "--no-block", "hermes-gateway.service"]):
        try:
            subprocess.run(command, capture_output=True, timeout=10)
        except (OSError, subprocess.SubprocessError):
            pass
    return {"ok": True, "result": "{}"}


def job_integrity(mode, params):
    feed = base64.b64decode(params["input"]) if params.get("input") else b""
    environment = {"HARNESS_HOME": HOME_DIR, "HARNESS_STORE": STORE, "PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "LANG": "C.UTF-8"}
    try:
        done = subprocess.run(["/usr/bin/python3" if os.path.exists("/usr/bin/python3") else "python3", "-I", "-S", SCRIPT, mode], input=feed, capture_output=True, timeout=60, env=environment, cwd="/")
    except (OSError, subprocess.SubprocessError) as error:
        return {"ok": False, "error": str(error)}
    if done.returncode != 0:
        return {"ok": False, "error": done.stderr.decode(errors="replace")[-300:] or "the check failed"}
    return {"ok": True, "result": done.stdout.decode(errors="replace")}


JOBS = {"window": job_window, "clean": job_clean, "live": job_live, "sweep": job_sweep, "thaw": job_thaw, "kill": job_kill, "block_gateway": job_block, "unblock_gateway": job_unblock}


def work(job):
    params = job.get("params") or {}
    mode = job.get("action")
    if mode not in MODES:
        return {"ok": False, "error": "unknown action"}
    try:
        if mode in JOBS:
            return JOBS[mode](params)
        return job_integrity(mode, params)
    except Exception as error:
        return {"ok": False, "error": str(error)[:300]}


def serve(job):
    reply = work(job)
    reply["id"] = job.get("id")
    try:
        privileged("POST", "/harness/guardian/result", json.dumps(reply).encode(), timeout=20)
    except Exception:
        pass


def main():
    os.makedirs(STORE, mode=0o700, exist_ok=True)
    os.chmod(STATE_DIR, 0o700)
    os.makedirs(ROOT_CGROUP, exist_ok=True)
    try:
        with open(STATE) as handle:
            WINDOWS.update(json.load(handle))
    except (OSError, ValueError):
        pass
    threading.Thread(target=connector, daemon=True).start()
    threading.Thread(target=scanner, daemon=True).start()
    open("/run/harness-guardian.ready", "w").close()
    log("started as root (pid %d); talking to Dictator from a reserved vsock port" % os.getpid())
    while True:
        try:
            status, data = privileged("GET", "/harness/guardian/next?wait=25", timeout=40)
        except Exception:
            time.sleep(1)
            continue
        if status != 200 or not data:
            if status not in (200, 204):
                time.sleep(1)
            continue
        try:
            job = json.loads(data.decode())
        except ValueError:
            continue
        threading.Thread(target=serve, args=(job,), daemon=True).start()


if __name__ == "__main__":
    main()
"""#

    public static var serviceScript: String {
        return service.replacingOccurrences(of: "{{TRANSPORT}}", with: transport).replacingOccurrences(of: "{{TAINT}}", with: taint)
    }

    public static let unit = """
    [Unit]
    Description=Dictator guardian: checks and restores the agent's startup files and tracks its programs as root
    After=harness-bridge.service
    Before=hermes-gateway.service

    [Service]
    ExecStart=/usr/bin/python3 -I -S /opt/harness-guardian/guardian.py
    Restart=always
    RestartSec=2

    [Install]
    WantedBy=multi-user.target
    """

    public static let gatewayDropIn = """
    [Service]
    ExecStartPre=+/bin/sh -c 'test ! -e /var/lib/harness-guardian/gateway-blocked'
    """

    public static let resolverScript = """
    if systemctl list-unit-files systemd-resolved.service >/dev/null 2>&1 && systemctl cat systemd-resolved.service >/dev/null 2>&1; then
    upstream=$(awk '/^nameserver/ && $2 !~ /^127\\./ && $2 !~ /:/ {print $2; exit}' /run/systemd/resolve/resolv.conf 2>/dev/null)
    [ -n "$upstream" ] || upstream=$(ip route 2>/dev/null | awk '/^default/ {print $3; exit}')
    systemctl disable --now systemd-resolved.service >/dev/null 2>&1 || true
    systemctl mask systemd-resolved.service >/dev/null 2>&1 || true
    if [ -n "$upstream" ]; then
    rm -f /etc/resolv.conf
    printf 'nameserver %s\\n' "$upstream" > /etc/resolv.conf
    fi
    sed -i -E 's/^(hosts:.*)\\bresolve( \\[[^]]*\\])?/\\1/' /etc/nsswitch.conf
    echo "guardian: systemd-resolved is masked; name lookups use $upstream through the egress relay" | /usr/local/bin/harness-log
    fi

    """

    public static var bootScript: String {
        return """
        mkdir -p /opt/harness-guardian /var/lib/harness-guardian /etc/systemd/system/hermes-gateway.service.d
        chmod 700 /opt/harness-guardian /var/lib/harness-guardian
        rm -f /var/lib/harness-guardian/windows.json /run/harness-gateway-blocked
        [ -e /var/lib/harness-guardian/gateway-blocked ] && echo "guardian: the gateway stays off: the Hermes install changed after the agent read others' messages; update or reinstall the agent from Dictator" | /usr/local/bin/harness-log
        cat > /opt/harness-guardian/guardian.py <<'HARNESS_GUARDIAN_SERVICE'
        \(serviceScript)
        HARNESS_GUARDIAN_SERVICE
        cat > /opt/harness-guardian/integrity.py <<'HARNESS_GUARDIAN_INTEGRITY'
        \(IntegrityWatch.script)
        HARNESS_GUARDIAN_INTEGRITY
        chmod 600 /opt/harness-guardian/guardian.py /opt/harness-guardian/integrity.py
        cat > /etc/systemd/system/harness-guardian.service <<'HARNESS_GUARDIAN_UNIT'
        \(unit)
        HARNESS_GUARDIAN_UNIT
        cat > /etc/systemd/system/hermes-gateway.service.d/harness-guardian.conf <<'HARNESS_GUARDIAN_DROPIN'
        \(gatewayDropIn)
        HARNESS_GUARDIAN_DROPIN
        printf 'kernel.yama.ptrace_scope = 1\\n' > /etc/sysctl.d/99-harness-ptrace.conf
        sysctl -q -w kernel.yama.ptrace_scope=1 >/dev/null 2>&1 || echo "guardian: couldn't restrict ptrace" | /usr/local/bin/harness-log
        \(resolverScript)
        rm -f /run/harness-guardian.ready
        systemctl daemon-reload
        systemctl enable harness-guardian.service >/dev/null 2>&1 || true
        systemctl restart harness-guardian.service
        for attempt in $(seq 1 50); do [ -f /run/harness-guardian.ready ] && break; sleep 0.2; done
        [ -f /run/harness-guardian.ready ] || echo "guardian: not ready before the agent starts" | /usr/local/bin/harness-log

        """
    }
}
