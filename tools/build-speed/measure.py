import argparse
import json
import os
import re
import signal
import statistics
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
BUILDLOCK = os.path.join(REPO, "..", "loom-ui-refactoring", "tools", "buildlock.sh")

PROBE_SITES = {
    "TelegramUtils": ("packages/TelegramUtils/Sources/TelegramUtils/Notices.swift", "    let key = EngineRawValueBoxKey(length: 4)"),
    "TelegramTheme": ("packages/TelegramTheme/Sources/TelegramTheme/TelegramPresentationTheme.swift", "    precondition(Thread.isMainThread)\n    guard !wallpaperRefreshScheduled else { return }"),
    "InputDataUI": ("packages/InputDataUI/Sources/InputDataUI/LoomScreenModal.swift", "    private func prepareButton() {"),
    "SharedCore": ("packages/SharedCore/Sources/SharedCore/SharedCore.swift", "    public static func initializeOpenSSL() {"),
    "ChatUI": ("packages/ChatUI/Sources/ChatUI/LoomChatRows.swift", "    private func attachDrawnList() {"),
    "ChatListUI": ("packages/ChatListUI/Sources/ChatListUI/ChatListFolderDropSurface.swift", "    private func clearFeedback() {"),
    "SettingsUI": ("packages/SettingsUI/Sources/SettingsUI/EditAccountAvatarAcquisition.swift", "    private func reset() {"),
    "StarsUI": ("packages/StarsUI/Sources/StarsUI/GiftPresentation.swift", "    private func updateAvatarCache() {"),
    "PeerInfoUI": ("packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoController.swift", "    private func updateProfileCards() {"),
}

LOOM_PROBE = "packages/ChatUI/Sources/ChatUI/Loom/chat.dice.stake.loom"
STRINGS = "Telegram-Mac/en.lproj/Localizable.strings"
MAC = sys.platform == "darwin"
WINDOWS_LOCK_OFFSET = 1 << 30
SCENARIOS = ("body", "public", "internal", "loom", "strings", "noop")


def read(path):
    with open(os.path.join(REPO, path), "rb") as f:
        return f.read()


def write(path, data):
    with open(os.path.join(REPO, path), "wb") as f:
        f.write(data)


def probe_site(path):
    root = Path(REPO).resolve()
    supplied = Path(path)
    if supplied.is_absolute() or supplied.drive:
        raise ValueError("--site must be a checkout-relative file")
    try:
        resolved = (root / supplied).resolve(strict=True)
        relative = resolved.relative_to(root)
    except (OSError, RuntimeError, ValueError):
        raise ValueError("--site must resolve to a file inside this checkout") from None
    if not resolved.is_file():
        raise ValueError("--site must resolve to a file inside this checkout")
    return str(relative)


def save_edit(path, original, edited):
    target = Path(REPO, path).resolve(strict=True)
    write(path, edited)
    return path, original, edited, target


def restore(path, original, edited, target):
    try:
        if Path(REPO, path).resolve(strict=True) != target:
            raise SystemExit(f"{path} now resolves to another file. Skipping undo. Check for a leftover probe.")
        current = read(path)
    except FileNotFoundError:
        raise SystemExit(f"{path} disappeared during the build. Skipping undo.") from None
    if current != edited:
        raise SystemExit(f"{path} changed during the build. Skipping undo. Check for a leftover probe.")
    write(path, original)


def apply_edit(scenario, module, site):
    if scenario == "noop":
        return None
    if scenario == "loom":
        original = read(LOOM_PROBE)
        return save_edit(LOOM_PROBE, original, original + b"\n")
    if scenario == "strings":
        original = read(STRINGS)
        text = original.decode("utf-16") + '\n"BuildSpeed.Probe" = "Probe";\n'
        return save_edit(STRINGS, original, text.encode("utf-16"))
    path, anchor = site or PROBE_SITES[module]
    original = read(path)
    text = original.decode("utf-8")
    newline = "\r\n" if "\r\n" in text else "\n"
    if scenario == "body":
        if "\n" in anchor and anchor not in text:
            anchor = anchor.replace("\r\n", "\n").replace("\n", newline)
        index = text.index(anchor) + len(anchor)
        text = text[:index] + newline + "        _ = 0" + text[index:]
    elif scenario in ("public", "internal"):
        access = "public " if scenario == "public" else ""
        text += f"{newline}{access}let buildSpeedProbe{module} = 0{newline}"
    return save_edit(path, original, text.encode("utf-8"))


def command_for(folder, extra, package=None):
    folder = str(Path(folder).absolute())
    if not MAC:
        return [sys.executable, "-B", "packages/TelegramHost/build.py", "--engine", folder, "--only-app"] + extra
    command = ["scripts/xcodebuild-debug.sh"]
    if package:
        command = ["xcodebuild", "-scheme", package, "-configuration", "Debug"]
    return command + [
        "-destination", "platform=macOS,arch=arm64",
        "-derivedDataPath", folder,
        "MACOSX_DEPLOYMENT_TARGET=12.0", "-showBuildTimingSummary",
    ] + extra + ["build"]


class Cancellation:
    def __init__(self):
        self.signum = None

    def request(self, signum, _frame):
        if self.signum is None:
            self.signum = signum

    def check(self):
        if self.signum == signal.SIGINT:
            raise KeyboardInterrupt
        if self.signum is not None:
            raise SystemExit(128 + self.signum)

    def call_windows(self, command, *, cwd, env, stdout, stderr):
        import _winapi
        import ctypes
        import msvcrt
        from contextlib import ExitStack
        from ctypes.wintypes import DWORD, HANDLE

        class BasicAccounting(ctypes.Structure):
            _fields_ = [("times", ctypes.c_int64 * 4), ("page_faults", DWORD),
                        ("total", DWORD), ("active", DWORD), ("terminated", DWORD)]

        if stderr != subprocess.STDOUT:
            raise ValueError("Expected a combined build log")
        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.CreateJobObjectW.restype = HANDLE
        with ExitStack() as stack:
            job = kernel.CreateJobObjectW(None, None)
            if not job:
                raise ctypes.WinError(ctypes.get_last_error())
            stack.callback(_winapi.CloseHandle, job)

            with ExitStack() as inherited:
                def duplicate(handle):
                    current = _winapi.GetCurrentProcess()
                    copy = _winapi.DuplicateHandle(current, handle, current, 0, True, _winapi.DUPLICATE_SAME_ACCESS)
                    inherited.callback(_winapi.CloseHandle, copy)
                    return copy

                stdin = _winapi.GetStdHandle(_winapi.STD_INPUT_HANDLE)
                if not stdin:
                    stdin = msvcrt.get_osfhandle(inherited.enter_context(open(os.devnull, "rb")).fileno())
                source = duplicate(stdin)
                log = duplicate(msvcrt.get_osfhandle(stdout.fileno()))
                startup = subprocess.STARTUPINFO(dwFlags=subprocess.STARTF_USESTDHANDLES,
                                                 hStdInput=source, hStdOutput=log, hStdError=log,
                                                 lpAttributeList={"handle_list": [source, log]})
                create_suspended = 0x00000004
                process, thread, _, _ = _winapi.CreateProcess(
                    command[0], subprocess.list2cmdline(command), None, None, True,
                    create_suspended | subprocess.CREATE_NEW_PROCESS_GROUP, env, cwd, startup)
                stack.callback(_winapi.CloseHandle, process)
                inherited.callback(_winapi.CloseHandle, thread)
                if (not kernel.AssignProcessToJobObject(HANDLE(job), HANDLE(process))
                        or kernel.ResumeThread(HANDLE(thread)) == -1):
                    error = ctypes.WinError(ctypes.get_last_error())
                    _winapi.TerminateProcess(process, 1)
                    _winapi.WaitForSingleObject(process, _winapi.INFINITE)
                    raise error

            while self.signum is None:
                status = _winapi.WaitForSingleObject(process, 20)
                if status == _winapi.WAIT_OBJECT_0 and self.signum is None:
                    return _winapi.GetExitCodeProcess(process)

            if not kernel.TerminateJobObject(HANDLE(job), 1):
                raise ctypes.WinError(ctypes.get_last_error())
            _winapi.WaitForSingleObject(process, _winapi.INFINITE)
            accounting = BasicAccounting()
            basic_accounting_info = 1
            while True:
                if not kernel.QueryInformationJobObject(HANDLE(job), basic_accounting_info,
                                                        ctypes.byref(accounting), ctypes.sizeof(accounting), None):
                    raise ctypes.WinError(ctypes.get_last_error())
                if not accounting.active:
                    break
                time.sleep(0.01)
        self.check()

    def call(self, command, **kwargs):
        self.check()
        if os.name == "nt":
            return self.call_windows(command, **kwargs)
        with subprocess.Popen(command, start_new_session=True, **kwargs) as child:
            while self.signum is None:
                try:
                    return child.wait(timeout=0.02)
                except subprocess.TimeoutExpired:
                    pass

            for signum in (self.signum, signal.SIGKILL):
                try:
                    os.killpg(child.pid, signum)
                except ProcessLookupError:
                    break
                except PermissionError:
                    if sys.platform != "darwin" or child.poll() is None:
                        raise
                    break
                if signum != signal.SIGKILL:
                    time.sleep(1)
            child.wait()
        self.check()


@contextmanager
def cancellation_signals():
    if os.name not in ("posix", "nt"):
        yield None
        return

    cancellation = Cancellation()
    previous = {}
    try:
        stop = signal.SIGBREAK if os.name == "nt" else signal.SIGTERM
        for signum in (stop, signal.SIGINT):
            previous[signum] = signal.signal(signum, cancellation.request)
        yield cancellation
    finally:
        for signum, handler in previous.items():
            signal.signal(signum, handler)


def build(folder, output, extra, package, cancellation=None):
    command = command_for(folder, extra, package)
    directory = os.path.join(REPO, "packages", package) if package else REPO
    if MAC and os.path.exists(BUILDLOCK):
        command = [BUILDLOCK] + command
    env = None
    if MAC and package:
        env = os.environ.copy()
        env.pop("CODEX_TOOL_CALL_ID", None)
    start = time.time()
    call = cancellation.call if cancellation else subprocess.call
    status = call(command, cwd=directory, env=env, stdout=output, stderr=subprocess.STDOUT)
    return status, time.time() - start


def count_swiftpm(text: str) -> dict[str, object]:
    steps = re.findall(
        r"^\[\d+/\d+\] (Compiling|Emitting module|Linking) (\S+)(?: ([^\r\n]+?\.swift))?[ \t]*\r?$",
        text,
        re.MULTILINE,
    )
    progress = {} if steps else dict.fromkeys(re.findall(r"^\[\d+\s/\s\d+\] (\S+)$", text, re.MULTILINE))
    if progress:
        return {
            "swift_files": None,
            "modules_rebuilt": None,
            "targets_relinked": None,
            "relinked": [],
            "progress_target_count": sum(1 for name in progress if not name.endswith("-product") and "_" not in name),
            "progress_products": [name.removesuffix("-product") for name in progress if name.endswith("-product")],
            "compiled_per_target": {},
            "timing": {},
        }
    compiled = {(target, name) for kind, target, name in steps if kind == "Compiling" and name}
    links = [target for kind, target, _ in steps if kind == "Linking"]
    per_target = {}
    for target, _ in compiled:
        per_target[target] = per_target.get(target, 0) + 1
    return {
        "swift_files": len(compiled),
        "modules_rebuilt": len({target for kind, target, _ in steps if kind == "Emitting module"}),
        "targets_relinked": len(links),
        "relinked": links,
        "compiled_per_target": dict(sorted(per_target.items(), key=lambda item: -item[1])),
        "timing": {},
    }


def read_log(log):
    with open(log, encoding="utf-8", errors="replace") as f:
        return f.read()


def count(log):
    text = read_log(log)
    return count_xcode(text) if MAC else count_swiftpm(text)


def count_xcode(text):
    compiled = re.findall(r"^SwiftCompile normal \S+ (/.+\.swift) \(in target '([^']+)'", text, re.M)
    per_target = {}
    for _, target in dict.fromkeys(compiled):
        per_target[target] = per_target.get(target, 0) + 1
    if match := re.search(r"^[ \t]*Build Timing Summary[ \t]*\r?$", text, re.M):
        steps, summary = text[:match.start()], text[match.end():]
    else:
        steps, summary = text, ""
    timing = re.findall(r"^(\w[\w ]*?) \((\d+) tasks?\) \| ([\d.]+) seconds", summary, re.M)
    links = re.findall(r"^Ld ((?:\\.|[^\s\\])+)", steps, re.M)
    return {
        "swift_files": len(set(path for path, _ in compiled)),
        "modules_rebuilt": len(set(re.findall(r"^SwiftEmitModule normal \S+ .*?\(in target '([^']+)'", text, re.M))),
        "targets_relinked": len(links),
        "relinked": [link.rsplit("/", 1)[-1].replace(r"\ ", " ") for link in links],
        "compiled_per_target": dict(sorted(per_target.items(), key=lambda item: -item[1])),
        "timing": {name: [int(tasks), float(seconds)] for name, tasks, seconds in timing},
    }


def run(label, folder, out, extra, package, saved=None, cancellation=None):
    try:
        if cancellation:
            cancellation.check()
        slug = re.sub(r"[^A-Za-z0-9]+", "-", label).strip("-")
        stem = os.path.join(out, "log-%s" % slug)
        log = stem + ".txt"
        number = 1
        while True:
            try:
                output = open(log, "x")
                break
            except FileExistsError:
                number += 1
                log = f"{stem}-{number}.txt"
        with output:
            status, wall = build(folder, output, extra, package, cancellation)
    finally:
        if saved:
            restore(*saved)
    if cancellation:
        cancellation.check()
    result = count(log)
    result.update({"label": label, "status": status, "wall_seconds": round(wall, 1), "log": log})
    with open(os.path.join(out, "results.jsonl"), "a") as f:
        f.write(json.dumps(result) + "\n")
    brief = {key: result[key] for key in ("label", "status", "wall_seconds", "swift_files", "modules_rebuilt", "targets_relinked")}
    print(json.dumps(brief), flush=True)
    if status != 0:
        excerpt = read_log(log)[-3000:]
        if sys.stdout.encoding:
            excerpt = excerpt.encode(sys.stdout.encoding, errors="backslashreplace").decode(sys.stdout.encoding)
        print(excerpt)
    return result


def main():
    parser = argparse.ArgumentParser(description="Measure one incremental Debug build scenario from docs/BUILD_SPEED.md: make the edit, build, undo it, build again.")
    parser.add_argument("scenario", choices=SCENARIOS)
    parser.add_argument("module", nargs="?", default="", help="module whose probe site is edited (body, public, internal): " + ", ".join(sorted(PROBE_SITES)))
    parser.add_argument("--dd", help="on the Mac, the DerivedData folder, the same for every measurement")
    parser.add_argument("--xcode-package", metavar="NAME", help="on the Mac, build scheme NAME in packages/NAME instead of the app")
    parser.add_argument("--engine", default=os.environ.get("TELEGRAM_ENGINE"), help="on Linux and Windows, the staged engine that packages/TelegramHost/build.py needs (default: TELEGRAM_ENGINE)")
    parser.add_argument("--runs", type=int, default=1, help="repeat the scenario and print the median and the range")
    output = "." if MAC else os.path.join(REPO, "packages", "TelegramHost", ".build", "measurements")
    parser.add_argument("--out", default=output, help="folder for logs and results.jsonl (default: %(default)s)")
    parser.add_argument("--site", nargs=2, metavar=("FILE", "ANCHOR"), help="edit this repo-relative file after the first occurrence of ANCHOR instead of the module's probe site")
    parser.add_argument("--label", default="")
    parser.add_argument("--build-arg", "--xcodebuild-arg", action="append", default=[], help="extra argument of xcodebuild or build.py, repeatable")
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    if args.scenario in ("body", "public", "internal") and not (args.module in PROBE_SITES or args.site):
        parser.error("pick a module with a probe site or pass --site")
    if args.xcode_package:
        if not MAC:
            parser.error("--xcode-package requires macOS")
        manifest = os.path.join(REPO, "packages", args.xcode_package, "Package.swift")
        if not re.fullmatch(r"[\w-]+", args.xcode_package) or not os.path.isfile(manifest):
            parser.error("expected a package name under packages/")
    if args.site and args.scenario in ("body", "public", "internal"):
        try:
            args.site[0] = probe_site(args.site[0])
        except ValueError as error:
            parser.error(str(error))
    folder = args.dd if MAC else args.engine
    if not folder:
        parser.error("--dd is needed on the Mac" if MAC else "--engine is needed on Linux and Windows")
    with open(__file__, "rb") as script:
        try:
            if sys.platform == "win32":
                import msvcrt
                script.seek(WINDOWS_LOCK_OFFSET)
                msvcrt.locking(script.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(script, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as error:
            sys.exit(f"Cannot lock this checkout for measurement. Run one measurement at a time. {error}")
        try:
            with cancellation_signals() as cancellation:
                run_scenario(args, folder, cancellation)
                if cancellation:
                    cancellation.check()
        finally:
            if sys.platform == "win32":
                msvcrt.locking(script.fileno(), msvcrt.LK_UNLCK, 1)


def run_scenario(args, folder, cancellation=None):
    os.makedirs(args.out, exist_ok=True)
    label = " ".join(part for part in (args.scenario, args.module, args.xcode_package, args.label) if part)
    results = {}
    for number in range(args.runs):
        if cancellation:
            cancellation.check()
        if args.site and args.scenario in ("body", "public", "internal"):
            try:
                current = probe_site(args.site[0])
            except ValueError as error:
                sys.exit(str(error))
            if current != args.site[0]:
                sys.exit("--site now resolves to another file; refusing to edit it")
        saved = apply_edit(args.scenario, args.module, args.site)
        results.setdefault("edit", []).append(run(f"{label} edit {number + 1}", folder, args.out, args.build_arg, args.xcode_package, saved, cancellation))
        if saved:
            results.setdefault("undo", []).append(run(f"{label} undo {number + 1}", folder, args.out, args.build_arg, args.xcode_package, cancellation=cancellation))
    if cancellation:
        cancellation.check()
    if any(result["status"] for runs in results.values() for result in runs):
        sys.exit(f"A build failed. See {os.path.join(args.out, 'results.jsonl')} for each status and log.")
    for name, runs in results.items():
        times = [result["wall_seconds"] for result in runs]
        if len(times) > 1:
            print(f"{label} {name}: median {statistics.median(times)} s, {min(times)} to {max(times)} s, {len(times)} runs")


if __name__ == "__main__":
    main()
