#!/usr/bin/env python3
import argparse
import json
import mmap
import os
import re
import shutil
import struct
import subprocess
import sys
import uuid
from pathlib import Path

REPORT_LIMIT = 8 * 1024 * 1024
IMAGE_LIMIT, THREAD_LIMIT, FRAME_LIMIT = 4096, 1024, 1024
OFFSET_LIMIT = 1 << 48
PT_LOAD, PT_NOTE, NT_GNU_BUILD_ID = 1, 4, 3
CODEVIEW = 2
ZERO_UUID = str(uuid.UUID(int=0))


def elf_segments(data):
    if data[:6] != b"\x7fELF\x02\x01":
        return
    table, = struct.unpack_from("<Q", data, 32)
    size, count = struct.unpack_from("<HH", data, 54)
    for index in range(count):
        yield struct.unpack_from("<I4xQQ8xQ", data, table + size * index)


def elf_base(path):
    try:
        with path.open("rb") as file, mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
            for kind, place, address, _ in elf_segments(data):
                if kind == PT_LOAD:
                    return address - place
    except (OSError, ValueError, struct.error):
        pass
    return 0


def elf_identity(data):
    for kind, place, _, length in elf_segments(data):
        end = place + length
        while kind == PT_NOTE and place + 12 <= end:
            name, description, note = struct.unpack_from("<III", data, place)
            start = place + 12 + (name + 3 & ~3)
            if note == NT_GNU_BUILD_ID and data[place + 12:place + 16] == b"GNU\0":
                return data[start:start + description].hex()
            place = start + (description + 3 & ~3)
    return None


def windows_identity(data, name):
    if data[:2] != b"MZ":
        return None
    header, = struct.unpack_from("<I", data, 0x3C)
    if data[header:header + 4] != b"PE\0\0":
        return None
    count, size = struct.unpack_from("<H12xH", data, header + 6)
    optional = header + 24
    magic, = struct.unpack_from("<H", data, optional)
    if magic not in (0x10B, 0x20B) or size < (112 if magic == 0x20B else 96) + 8 * 7:
        return None
    directories = optional + (112 if magic == 0x20B else 96)
    address, length = struct.unpack_from("<II", data, directories + 8 * 6)
    for index in range(count):
        virtual, start, stored, raw = struct.unpack_from("<IIII", data, optional + size + 40 * index + 8)
        if start <= address < start + max(virtual, stored):
            for entry in range(raw + address - start, raw + address - start + length, 28):
                kind, place = struct.unpack_from("<12xI8xI", data, entry)
                if kind == CODEVIEW and data[place:place + 4] == b"RSDS":
                    age, = struct.unpack_from("<I", data, place + 20)
                    return f"{uuid.UUID(bytes_le=bytes(data[place + 4:place + 20]))} {age}"
    timestamp, symbols, symbols_count = struct.unpack_from("<III", data, header + 8)
    image_size, = struct.unpack_from("<I", data, optional + 56)
    alignment, = struct.unpack_from("<I", data, optional + 32)
    if not timestamp or not image_size or not symbols or not alignment:
        return None
    strings = symbols + 18 * symbols_count
    strings_size, = struct.unpack_from("<I", data, strings)
    if strings + strings_size > len(data):
        return None
    has_dwarf, first_debug, last_image = False, image_size, 0
    for index in range(count):
        section = optional + size + 40 * index
        section_name = data[section:section + 8].rstrip(b"\0")
        if section_name.startswith(b"/") and section_name[1:].isdigit():
            offset = int(section_name[1:])
            start = strings + offset
            end = data.find(b"\0", start, min(start + 64, strings + strings_size))
            if 4 <= offset < strings_size and end != -1:
                section_name = data[start:end]
        virtual, address, stored, raw = struct.unpack_from("<IIII", data, section + 8)
        if section_name.startswith((b".debug_", b".zdebug_")):
            first_debug = min(first_debug, address)
            if section_name in (b".debug_info", b".zdebug_info") and stored and raw and raw + stored <= len(data):
                has_dwarf = True
        else:
            last_image = max(last_image, address + max(virtual, stored))
    if not has_dwarf:
        return None
    sizes = {image_size}
    retained = (last_image + alignment - 1) // alignment * alignment
    if 0 < retained == first_debug < image_size:
        sizes.add(retained)
    return name.casefold(), timestamp, tuple(sorted(sizes))


def identity(path):
    try:
        with path.open("rb") as file:
            magic = file.read(4)
            if magic != b"\x7fELF" and magic[:2] != b"MZ":
                return None
            with mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
                return elf_identity(data) or windows_identity(data, path.name)
    except (OSError, ValueError, struct.error):
        return None


def index_symbols(folders):
    found, ambiguous = {}, set()
    for folder in folders:
        for path in sorted(Path(folder).rglob("*")):
            if path.is_file() and (key := identity(path)):
                keys = [(key[0], key[1], size) for size in key[2]] if isinstance(key, tuple) else [key]
                for one in keys:
                    if isinstance(one, tuple) and one in found and found[one].resolve() != path.resolve():
                        ambiguous.add(one)
                    found.setdefault(one, path)
    return {key: path for key, path in found.items() if key not in ambiguous}


def printable(value):
    return "".join(character if character.isprintable() else "?" for character in value)[:200]


def number(value, limit):
    if type(value) is not int or not 0 <= value < limit:
        raise ValueError(f"the report has {printable(repr(value))} where a number below {limit} belongs")
    return value


def listed(value, limit, what):
    if not isinstance(value, list) or len(value) > limit or not all(isinstance(one, dict) for one in value):
        raise ValueError(f"the report's {what} is not a list of at most {limit} entries")
    return value


def image_key(image):
    build = image.get("buildID")
    if isinstance(build, str) and re.fullmatch(r"(?:[0-9a-f]{2}){8,32}", build):
        return build
    identifier, age = image.get("uuid"), image.get("age")
    if isinstance(identifier, str) and re.fullmatch(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", identifier) and type(age) is int:
        if identifier != ZERO_UUID:
            return f"{identifier} {age}"
        name, timestamp, size = image.get("name"), image.get("timestamp"), image.get("size")
        if age == 0 and isinstance(name, str) and name and not any(c in name for c in "/\\\0"):
            if all(type(value) is int and 0 < value < 1 << 32 for value in (timestamp, size)):
                return name.casefold(), timestamp, size
    return None


def read_report(path):
    with Path(path).open("rb") as file:
        data = file.read(REPORT_LIMIT + 1)
    if len(data) > REPORT_LIMIT:
        raise ValueError(f"the report is larger than {REPORT_LIMIT} bytes")
    try:
        body = json.loads(data.decode("utf-8").split("\n", 1)[-1])
        images = listed(body["usedImages"], IMAGE_LIMIT, "usedImages")
        threads = []
        for thread in listed(body["threads"], THREAD_LIMIT, "threads"):
            frames = [(number(frame.get("imageIndex"), len(images)), number(frame.get("imageOffset"), OFFSET_LIMIT))
                      for frame in listed(thread.get("frames"), FRAME_LIMIT, "frames")]
            threads.append((thread.get("triggered") is True, frames))
    except (KeyError, TypeError, RecursionError, UnicodeError, json.JSONDecodeError) as error:
        raise ValueError(f"this is no crash report: {type(error).__name__}") from None
    return images, threads


def find_symbolizer() -> str | None:
    if tool := shutil.which("llvm-symbolizer") or shutil.which("llvm-symbolizer-18") or shutil.which("llvm-symbolizer-19"):
        return tool
    if sys.platform != "linux":
        return None

    versioned: set[tuple[int, str]] = set()
    for folder in dict.fromkeys(os.get_exec_path()):
        try:
            for entry in Path(folder).iterdir():
                if match := re.fullmatch(r"llvm-symbolizer-([0-9]+)", entry.name):
                    versioned.add((int(match[1]), entry.name))
        except OSError:
            continue
    for _, name in sorted(versioned, reverse=True):
        if tool := shutil.which(name):
            return tool
    return None


def symbolizer():
    found = find_symbolizer()
    if not found:
        sys.exit("llvm-symbolizer is not on PATH: it comes with Swift and with LLVM")
    return found


def places(tool, path, offsets, relative):
    if not relative and (base := elf_base(path)):
        offsets = [base + offset for offset in offsets]
    command = [tool, f"--obj={path}", *(["--relative-address"] if relative else [])]
    environment = os.environ.copy()
    environment.pop("LLVM_SYMBOLIZER_OPTS", None)
    text = subprocess.run(command, check=True, capture_output=True, encoding="utf-8", errors="replace",
                          env=environment, input="\n".join(map(hex, offsets)) + "\n").stdout
    blocks = [block.splitlines() for block in text.strip("\n").split("\n\n")]
    return [list(zip(block[::2], block[1::2])) for block in blocks]


def demangled(names):
    tool = shutil.which("swift-demangle")
    if not tool or not names:
        return {}
    done = subprocess.run([tool, "--simplified"], input="\n".join(names), capture_output=True, encoding="utf-8", errors="replace")
    lines = done.stdout.splitlines()
    return dict(zip(names, lines)) if done.returncode == 0 and len(lines) == len(names) else {}


def symbolicate(report, folders):
    images, threads = read_report(report)
    symbols = index_symbols(folders)
    wanted = {}
    for _, frames in threads:
        for position, (index, offset) in enumerate(frames):
            wanted.setdefault(index, set()).add(max(offset - (position > 0), 0))
    found = {}
    tool = None
    for index, offsets in wanted.items():
        key = image_key(images[index])
        if path := symbols.get(key):
            tool = tool or symbolizer()
            ordered = sorted(offsets)
            found.update(zip(((index, offset) for offset in ordered), places(tool, path, ordered, isinstance(key, tuple) or " " in key)))
    names = demangled(sorted({name for inlined in found.values() for name, _ in inlined}))
    lines = []
    for number_of_thread, (triggered, frames) in enumerate(threads):
        lines.append(f"Thread {number_of_thread}{' (crashed)' if triggered else ''}:")
        for position, (index, offset) in enumerate(frames):
            image = printable(str(images[index].get("name") or "?"))
            inlined = found.get((index, max(offset - (position > 0), 0)))
            if not inlined or inlined[0][0] == "??":
                why = "no symbols" if index not in wanted or symbols.get(image_key(images[index])) is None else "unknown address"
                lines.append(f"  {position:3} {image} +{offset:#x} ({why})")
                continue
            for name, place in inlined:
                lines.append(f"  {position:3} {image} +{offset:#x} {names.get(name, name)} at {place}")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description="Turn the addresses of a crash report of the Linux or Windows app into functions and lines")
    parser.add_argument("report", type=Path, help="the .ips file that a user sent")
    parser.add_argument("symbols", type=Path, nargs="+", help="the -symbols folder of the package the report comes from, then the package folder")
    options = parser.parse_args()
    try:
        sys.stdout.write(symbolicate(options.report, options.symbols))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))


if __name__ == "__main__":
    main()
