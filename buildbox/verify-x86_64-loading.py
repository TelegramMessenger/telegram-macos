#!/usr/bin/env python3

import os
import plistlib
import struct
import subprocess
import sys
from collections import deque
from pathlib import Path


MINIMUM_MACOS = (10, 13, 0)
FOCUS_MINIMUM_MACOS = (13, 0, 0)
FOCUS_EXECUTABLE = "Contents/Extensions/FocusIntents.appex/Contents/MacOS/Telegram Focus Filters"
SYSTEM_SWIFT_MACOS = (10, 14, 4)
SYSTEM_SWIFT_FOLDER = "/usr/lib/swift/"
SWIFT_NETWORK_MONITOR_METADATA = "_$s7Network13NWPathMonitorCMa"

FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
MH_MAGIC = 0xFEEDFACE
MH_MAGIC_64 = 0xFEEDFACF
MH_CIGAM = 0xCEFAEDFE
MH_CIGAM_64 = 0xCFFAEDFE
CPU_TYPE_X86_64 = 0x01000007
CPU_NAMES = {0x01000007: "x86_64", 0x0100000C: "arm64", 7: "i386", 12: "arm", 18: "ppc"}

MH_EXECUTE = 2
MH_DYLIB = 6
MH_BUNDLE = 8
LOADABLE_TYPES = {MH_EXECUTE, MH_DYLIB, MH_BUNDLE}

LC_LOAD_DYLIB = 0x0C
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_LAZY_LOAD_DYLIB = 0x20
LC_LOAD_UPWARD_DYLIB = 0x80000023
DYLIB_COMMANDS = {LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_LAZY_LOAD_DYLIB, LC_LOAD_UPWARD_DYLIB}
LC_RPATH = 0x8000001C
LC_VERSION_MIN_MACOSX = 0x24
LC_BUILD_VERSION = 0x32
PLATFORM_MACOS = 1


class Image:
    def __init__(self, path, file_type, architectures):
        self.path = path
        self.file_type = file_type
        self.architectures = architectures
        self.has_x86_64 = False
        self.minimums = []
        self.dependencies = []
        self.rpaths = []


def version_text(version):
    major, minor, patch = version
    return f"{major}.{minor}.{patch}" if patch else f"{major}.{minor}"


def decode_version(value):
    return (value >> 16, (value >> 8) & 0xFF, value & 0xFF)


def c_string(data, offset):
    return data[offset:].split(b"\0", 1)[0].decode("utf-8", "replace")


def slices(handle, size):
    header = handle.read(8)
    if len(header) < 4:
        return None
    magic = struct.unpack(">I", header[:4])[0]
    if magic in (FAT_MAGIC, FAT_MAGIC_64):
        count = struct.unpack(">I", header[4:8])[0]
        if not 0 < count <= 16:
            return None
        entry_format = ">iiIII" if magic == FAT_MAGIC else ">iiQQII"
        entry_size = struct.calcsize(entry_format)
        table = handle.read(entry_size * count)
        if len(table) < entry_size * count:
            return None
        result = []
        for index in range(count):
            cpu_type, _, offset, length = struct.unpack_from(entry_format, table, index * entry_size)[:4]
            if offset + length > size:
                return None
            result.append((cpu_type, offset))
        return result
    if magic in (MH_CIGAM, MH_CIGAM_64):
        handle.seek(4)
        return [(struct.unpack("<i", handle.read(4))[0], 0)]
    if magic in (MH_MAGIC, MH_MAGIC_64):
        handle.seek(4)
        return [(struct.unpack(">i", handle.read(4))[0], 0)]
    return None


def read_image(path):
    size = path.stat().st_size
    with path.open("rb") as handle:
        found = slices(handle, size)
        if not found:
            return None
        architectures = [CPU_NAMES.get(cpu_type, hex(cpu_type)) for cpu_type, _ in found]
        x86_64 = [offset for cpu_type, offset in found if cpu_type == CPU_TYPE_X86_64]
        handle.seek((x86_64 or [found[0][1]])[0])
        header = handle.read(32)
        if len(header) < 16:
            return None
        if struct.unpack("<I", header[:4])[0] in (MH_MAGIC, MH_MAGIC_64):
            file_type = struct.unpack("<I", header[12:16])[0]
        else:
            file_type = struct.unpack(">I", header[12:16])[0]
        if file_type not in LOADABLE_TYPES:
            return None
        image = Image(path, file_type, architectures)
        if not x86_64:
            return image
        magic, _, _, file_type, count, commands_size = struct.unpack("<IiiIII", header[:24])
        if magic != MH_MAGIC_64:
            raise ValueError(f"{path}: the x86_64 slice is not a 64-bit Mach-O")
        image.has_x86_64 = True
        commands = handle.read(commands_size)
    position = 0
    for _ in range(count):
        if position + 8 > len(commands):
            raise ValueError(f"{path}: truncated load commands")
        command, command_size = struct.unpack_from("<II", commands, position)
        if command_size < 8 or position + command_size > len(commands):
            raise ValueError(f"{path}: malformed load command {hex(command)}")
        body = commands[position:position + command_size]
        if command in DYLIB_COMMANDS:
            image.dependencies.append((c_string(body, struct.unpack_from("<I", body, 8)[0]), command == LC_LOAD_WEAK_DYLIB))
        elif command == LC_RPATH:
            image.rpaths.append(c_string(body, struct.unpack_from("<I", body, 8)[0]))
        elif command == LC_VERSION_MIN_MACOSX:
            image.minimums.append(decode_version(struct.unpack_from("<I", body, 8)[0]))
        elif command == LC_BUILD_VERSION:
            platform, minimum = struct.unpack_from("<II", body, 8)
            if platform == PLATFORM_MACOS:
                image.minimums.append(decode_version(minimum))
        position += command_size
    return image


class Checker:
    def __init__(self, app):
        self.app = Path(app)
        if not (self.app / "Contents").is_dir():
            raise ValueError(f"not an app bundle: {app}")
        self.root = self.app.resolve()
        self.images = {}
        self.problems = []
        self.reached = set()
        self.missing = {}
        self.unloadable = {}
        self.loaders = {}
        for folder, _, names in os.walk(self.root):
            for name in names:
                path = Path(folder) / name
                if path.is_symlink() or not path.is_file():
                    continue
                image = read_image(path)
                if image:
                    self.images[path] = image

    def name(self, path):
        try:
            return str(path.relative_to(self.root))
        except ValueError:
            return str(path)

    def listed(self, paths):
        names = [self.name(path) for path in paths]
        if len(names) > 3:
            return ", ".join(names[:3]) + f" and {len(names) - 3} more"
        return ", ".join(names)

    def check_image(self, image):
        if not image.has_x86_64:
            return
        if not image.minimums:
            self.problems.append(f"{self.name(image.path)} has no macOS minimum version for x86_64")
            return
        minimum = max(image.minimums)
        loaders = self.loaders.get(image.path)
        standalone_focus = image.file_type == MH_EXECUTE and self.name(image.path) == FOCUS_EXECUTABLE and not loaders
        supported = FOCUS_MINIMUM_MACOS if standalone_focus else MINIMUM_MACOS
        if minimum > supported:
            users = f"; loaded by {self.listed(loaders)}" if loaders else ""
            product = "the Focus extension" if standalone_focus else "the app"
            self.problems.append(f"{self.name(image.path)} needs macOS {version_text(minimum)} on x86_64, {product} supports {version_text(supported)}{users}")
        if minimum < SYSTEM_SWIFT_MACOS:
            for dependency, weak in image.dependencies:
                if dependency.startswith(SYSTEM_SWIFT_FOLDER) and not weak:
                    self.problems.append(f"{self.name(image.path)} loads {dependency}, which macOS before {version_text(SYSTEM_SWIFT_MACOS)} doesn't have; link it through @rpath")

    def expand(self, path, loader, executable):
        if path.startswith("@executable_path"):
            return Path(str(executable.parent) + path[len("@executable_path"):])
        if path.startswith("@loader_path"):
            return Path(str(loader.parent) + path[len("@loader_path"):])
        if path.startswith("/"):
            return Path(path)
        return None

    def bundled(self, path):
        if path is None:
            return None
        real = path.resolve()
        if self.root not in real.parents or not real.is_file():
            return None
        return real

    def resolve(self, dependency, loader, stack, executable):
        if not dependency.startswith("@rpath/"):
            path = self.expand(dependency, loader, executable)
            return self.bundled(path), [self.name(path.resolve())] if path else []
        searched = []
        for rpath, owner in stack:
            base = self.expand(rpath, owner, executable)
            if base is None or os.path.normpath(str(base)) == SYSTEM_SWIFT_FOLDER.rstrip("/"):
                continue
            searched.append(self.name(base.resolve()))
            found = self.bundled(base / dependency[len("@rpath/"):])
            if found:
                return found, []
        return None, searched

    def own_stack(self, image, stack):
        result = [(rpath, image.path) for rpath in image.rpaths]
        for entry in stack:
            if entry not in result:
                result.append(entry)
        return tuple(result)

    def walk(self, start, stack, executable):
        queue = deque([(start, self.own_stack(self.images[start], stack))])
        seen = set()
        while queue:
            path, stack = queue.popleft()
            if (path, stack) in seen:
                continue
            seen.add((path, stack))
            self.reached.add(path)
            for dependency, weak in self.images[path].dependencies:
                target, searched = self.resolve(dependency, path, stack, executable)
                if target is None:
                    if not weak and not dependency.startswith("/"):
                        entry = self.missing.setdefault(dependency, ({}, {}))
                        entry[0][path] = None
                        entry[1].update(dict.fromkeys(searched))
                    continue
                self.loaders.setdefault(target, {})[path] = None
                image = self.images.get(target)
                if image is None or not image.has_x86_64:
                    self.unloadable.setdefault(target, {})[path] = None
                    continue
                queue.append((target, self.own_stack(image, stack)))

    def main_executable(self):
        with (self.app / "Contents" / "Info.plist").open("rb") as handle:
            name = plistlib.load(handle).get("CFBundleExecutable")
        path = (self.root / "Contents" / "MacOS" / str(name)).resolve()
        if path not in self.images or not self.images[path].has_x86_64:
            raise ValueError(f"{self.app} has no x86_64 main executable {name}")
        return path

    def check_main_network_imports(self, path):
        imports = subprocess.check_output(["xcrun", "nm", "-arch", "x86_64", "-m", "-u", path], text=True)
        for line in imports.splitlines():
            if line.split()[-3:] == [SWIFT_NETWORK_MONITOR_METADATA, "(from", "Network)"]:
                self.problems.append(f"{self.name(path)} imports Swift NWPathMonitor metadata from Network.framework, which lacks that export on macOS Ventura")
                return

    def run(self):
        if not self.images:
            raise ValueError(f"no Mach-O binaries found in {self.app}")
        main = self.main_executable()
        self.check_main_network_imports(main)
        executables = [path for path, image in self.images.items() if image.file_type == MH_EXECUTE and image.has_x86_64]
        for executable in sorted(executables):
            self.walk(executable, (), executable)
        for path, image in sorted(self.images.items()):
            if path not in self.reached and image.has_x86_64:
                self.walk(path, self.own_stack(self.images[main], ()), main)
        for image in self.images.values():
            self.check_image(image)
        for dependency, (loaders, searched) in self.missing.items():
            places = ", ".join(searched) if searched else "no runpath outside /usr/lib/swift"
            self.problems.append(f"{dependency} can't be found on x86_64 macOS {version_text(MINIMUM_MACOS)} (searched {places}); needed by {self.listed(loaders)}")
        for path, image in sorted(self.images.items()):
            if not image.has_x86_64:
                loaders = self.unloadable.get(path)
                users = f"; loaded by {self.listed(loaders)}" if loaders else ""
                self.problems.append(f"{self.name(path)} has no x86_64 slice ({' '.join(image.architectures)}){users}")
        for path in self.unloadable:
            if path not in self.images:
                self.problems.append(f"{self.name(path)} is not a loadable Mach-O; loaded by {self.listed(self.unloadable[path])}")
        return self.problems


def check(app):
    checker = Checker(app)
    problems = checker.run()
    return problems, len(checker.images), len([image for image in checker.images.values() if image.file_type == MH_EXECUTE])


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: verify-x86_64-loading.py <app bundle>")
    try:
        problems, binaries, executables = check(sys.argv[1])
    except (OSError, ValueError, struct.error, subprocess.CalledProcessError) as error:
        sys.exit(f"error: {error}")
    if problems:
        for problem in problems:
            print(f"error: {problem}", file=sys.stderr)
        sys.exit(f"error: {sys.argv[1]} failed Intel macOS compatibility checks (minimum macOS {version_text(MINIMUM_MACOS)})")
    print(f"x86_64 loading on macOS {version_text(MINIMUM_MACOS)} verified: {binaries} Mach-O binaries, {executables} executables")


if __name__ == "__main__":
    main()
