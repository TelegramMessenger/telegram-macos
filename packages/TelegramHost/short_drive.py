import atexit
import ctypes
import os
import shutil
import signal
import subprocess
import sys
import time
from contextlib import contextmanager, redirect_stdout
from ctypes import byref, sizeof
from ctypes.wintypes import DWORD, HANDLE, LPWSTR, USHORT
from functools import cache
from pathlib import Path
from string import ascii_uppercase
from threading import Lock

kernel = ctypes.WinDLL("kernel32", use_last_error=True)
kernel.CreateJobObjectW.restype = HANDLE
serial = Lock()
DRIVES = [letter + ":" for letter in reversed(ascii_uppercase)]
OBJ_CASE_INSENSITIVE = 0x40
SYMBOLIC_LINK_QUERY = 1
STATUS_OBJECT_NAME_COLLISION = ctypes.c_long(0xC0000035).value
JOB_OBJECT_BASIC_PROCESS_ID_LIST = 3
ERROR_MORE_DATA = 234


class UnicodeString(ctypes.Structure):
    _fields_ = [("length", USHORT), ("capacity", USHORT), ("buffer", LPWSTR)]

    def __init__(self, text):
        length = len(text.encode("utf-16-le"))
        if length > 65532:
            raise ValueError("Drive target too long")
        super().__init__(length, length + 2, text)


class ObjectAttributes(ctypes.Structure):
    _fields_ = [("size", DWORD), ("root", HANDLE), ("name", ctypes.POINTER(UnicodeString)),
                ("attributes", DWORD), ("security", HANDLE), ("quality", HANDLE)]


@contextmanager
def temporary_drive(folder, preferred):
    native = ctypes.WinDLL("ntdll")
    target = UnicodeString("\\??\\" + str(folder))
    devices = ctypes.create_unicode_buffer(32768)
    logical = kernel.GetLogicalDrives()
    if not logical:
        raise ctypes.WinError(ctypes.get_last_error())
    free = []
    for drive in DRIVES:
        if kernel.QueryDosDeviceW(drive, devices, len(devices)):
            if devices.value.casefold() == target.buffer.casefold():
                sys.exit(f"{drive} already points to {folder}. Check for a running build before retrying")
        elif ctypes.get_last_error() == 2:
            if not logical & (1 << (ord(drive[0]) - ord("A"))):
                free.append(drive)
        else:
            raise ctypes.WinError(ctypes.get_last_error())
    for drive in sorted(free, key=lambda candidate: candidate.encode() != preferred):
        name = UnicodeString("\\??\\" + drive)
        attributes = ObjectAttributes(sizeof(ObjectAttributes), None, ctypes.pointer(name), OBJ_CASE_INSENSITIVE)
        link = HANDLE()
        status = native.NtCreateSymbolicLinkObject(byref(link), SYMBOLIC_LINK_QUERY, byref(attributes), byref(target))
        if status == STATUS_OBJECT_NAME_COLLISION:
            continue
        if status:
            raise ctypes.WinError(native.RtlNtStatusToDosError(status))
        try:
            if not Path(drive + "/").samefile(folder):
                raise OSError(f"{drive} does not point to {folder}")
            yield drive
        finally:
            kernel.CloseHandle(link)
        return
    sys.exit("Free one drive letter: the command that links the app is too long for Windows without it")


@cache
def drive_guard():
    job = HANDLE(kernel.CreateJobObjectW(None, None))
    if not job:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        if not kernel.AssignProcessToJobObject(job, HANDLE(-1)):
            raise ctypes.WinError(ctypes.get_last_error())
    finally:
        kernel.CloseHandle(job)
    guard = subprocess.Popen([sys.executable, "-B", "-S", "-u", __file__], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
    atexit.register(guard.communicate, b"\n")
    return guard


class JobProcesses(ctypes.Structure):
    _fields_ = [("total", DWORD), ("count", DWORD), ("ids", ctypes.c_size_t * 2)]


def wait_for_children():
    processes = JobProcesses()
    owners = {os.getpid(), os.getppid()}
    while True:
        if kernel.QueryInformationJobObject(None, JOB_OBJECT_BASIC_PROCESS_ID_LIST, byref(processes), sizeof(processes), None):
            if processes.total == processes.count and owners.issuperset(processes.ids[:processes.count]):
                return
        elif ctypes.get_last_error() != ERROR_MORE_DATA:
            raise ctypes.WinError(ctypes.get_last_error())
        time.sleep(0.1)


@contextmanager
def short_drive(folder):
    with serial:
        guard = drive_guard()
        guard.stdin.write(str(folder).encode() + b"\n")
        drive = guard.stdout.readline().decode("ascii").strip()
        if drive not in DRIVES:
            sys.exit("Could not reserve a temporary drive for the build")
        result = b"failed\n"
        try:
            yield drive
            result = b"done\n"
        finally:
            guard.stdin.write(result)
            if guard.stdout.readline() != b"released\n":
                sys.exit("Failed to release the temporary drive")


def serve(folder):
    import build
    marker, modules = folder / "module-cache-drive", folder / "out/ModuleCache.noindex"
    with build.helper_cache_lock(marker):
        if marker.resolve() != marker or modules.resolve() != modules:
            sys.exit(f"Unexpected link in the module cache of {folder}")
        if marker.is_file() and marker.stat().st_nlink != 1:
            sys.exit(f"Unexpected hard link at {marker}")
        previous = marker.read_bytes() if marker.is_file() else b""
        preferred = previous.partition(b"\n")[0]
        if previous and preferred not in {drive.encode() for drive in DRIVES}:
            sys.exit(f"Unrecognized module cache marker at {marker}")
        with temporary_drive(folder, preferred) as drive:
            identity = f"{drive}\n{folder}".encode()
            if previous != identity:
                if modules.exists():
                    shutil.rmtree(modules)
                marker.write_bytes(identity)
            sys.__stdout__.buffer.write(drive.encode() + b"\n")
            result = sys.stdin.buffer.readline()
            if result != b"done\n":
                wait_for_children()
            return bool(result)


if __name__ == "__main__":
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    signal.signal(signal.SIGBREAK, signal.SIG_IGN)
    with redirect_stdout(sys.stderr):
        for line in sys.stdin.buffer:
            if line == b"\n":
                break
            if not serve(Path(line.rstrip(b"\n").decode())):
                break
            sys.__stdout__.buffer.write(b"released\n")
