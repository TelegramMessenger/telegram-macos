import argparse
import email.utils
import os
import plistlib
import shutil
import stat
import struct
import subprocess
import sys
import tarfile
import tempfile
import urllib.parse
import zipfile
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

SIGNER = Path(__file__).resolve().parents[2] / "buildbox/ed25519-sign.swift"
PROGRAMS = {"Telegram.exe": "windows", "Telegram.bin": "linux"}
PE_MACHINES = {0x8664: "x64", 0xAA64: "arm64"}
ELF_MACHINES = {62: "x64", 183: "arm64"}
FEED = """<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
<title>Telegram</title>
<item>
<title>{title}</title>
<description>{notes}</description>
<pubDate>{date}</pubDate>
{enclosures}
</item>
</channel>
</rss>
"""


def architecture(program, system):
    if system == "linux" and program[:4] == b"\x7fELF" and len(program) >= 20:
        return ELF_MACHINES.get(struct.unpack_from("<H", program, 18)[0])
    if system == "windows" and program[:2] == b"MZ" and len(program) >= 0x40:
        header = struct.unpack_from("<I", program, 0x3C)[0]
        if program[header:header + 4] == b"PE\0\0" and len(program) >= header + 6:
            return PE_MACHINES.get(struct.unpack_from("<H", program, header + 4)[0])
    return None


def package_system(files):
    return next((f"{system}-{machine}" for name, system in PROGRAMS.items() if (machine := architecture(files.get(name, b""), system))), None)


def tar_path(parts):
    if ".." in parts:
        return None
    return tuple(part for part in parts if part not in ("", "."))


def linux_entrypoint_problem(archive, entries, root):
    for name in ("Telegram", "Telegram.bin"):
        member = entries.get((root, name))
        if member is None:
            return f"does not contain a regular Linux entry point {name}"
        if not member.mode & stat.S_IXUSR:
            return f"contains Linux entry point {name} without owner execute permission"
        if name == "Telegram" and not member.mode & stat.S_IRUSR:
            with archive.extractfile(member) as file:
                if file.read(2) == b"#!":
                    return f"contains Linux launcher {name} without owner read permission"
    return None


def beginnings(path, wanted):
    found = {}
    roots = set()
    problem = None

    def parts_in_root(name, symlink, directory):
        nonlocal problem
        if symlink:
            raise ValueError("the updater cannot install symbolic links")
        parts = name.split("/")
        roots.add(parts[0])
        if parts[0] in ("", ".", "..") or len(roots) != 1:
            raise ValueError("archive must contain a single app directory")
        if len(parts) == 1 and not directory:
            raise ValueError("archive must contain a single app directory")
        relative = tar_path(parts[1:])
        if relative is None:
            raise ValueError("archive contains an unsafe path")
        if not directory and relative and relative[0].lower().startswith(".telegram-update") and problem is None:
            problem = f"contains reserved update path {'/'.join(relative)}"
        return parts

    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as archive:
            kinds = {}
            for member in archive.infolist():
                mode = member.external_attr >> 16
                directory = (member.is_dir() or
                             (member.create_system == 3 and stat.S_ISDIR(mode)) or
                             (member.create_system == 0 and bool(member.external_attr & 0x10)))
                parts = parts_in_root(member.filename, member.create_system == 3 and stat.S_ISLNK(mode), directory)
                canonical = tar_path(parts)
                kind = "directory" if directory else "file"
                if canonical in kinds and kinds[canonical] != kind:
                    raise ValueError("archive contains conflicting file types")
                kinds[canonical] = kind
                if len(parts) == 2 and parts[1] in wanted:
                    with archive.open(member) as file:
                        found[parts[1]] = file.read(1 << 16)
        if problem is None and (system := package_system(found)) and system.startswith("linux-"):
            problem = "is a ZIP archive for Linux; the updater needs a tar archive"
        return found, problem
    entries = {}
    kinds = {}
    special = None
    with tarfile.open(path) as archive:
        for member in archive:
            parts = parts_in_root(member.name, member.issym(), member.isdir())
            if special is None and member.isdev():
                special = member.name
            canonical = tar_path(parts)
            kind = "directory" if member.isdir() else "file"
            if canonical in kinds and kinds[canonical] != kind:
                raise ValueError("archive contains conflicting file types")
            kinds[canonical] = kind
            if canonical is not None:
                if member.isfile():
                    entries[canonical] = member
                elif member.islnk():
                    target = None if member.linkname.startswith("/") else tar_path(member.linkname.split("/"))
                    entries[canonical] = entries.get(target)
                else:
                    entries[canonical] = None
            if len(parts) == 2 and parts[1] in wanted:
                source = entries.get(canonical) if parts[1] == "Telegram.bin" else member
                if source is not None and source.isfile():
                    with archive.extractfile(source) as file:
                        found[parts[1]] = file.read(1 << 16)
        system = package_system(found)
        if problem is None and system and system.startswith("linux-"):
            problem = linux_entrypoint_problem(archive, entries, next(iter(roots)))
            if problem is None and special is not None:
                problem = f"contains unsupported special file {special}"
    return found, problem


def read_package(path):
    try:
        files, archive_problem = beginnings(path, {"Info.plist", *PROGRAMS})
        information = plistlib.loads(files["Info.plist"])
    except FileNotFoundError:
        sys.exit(f"{path} does not exist")
    except (OSError, KeyError, ValueError, tarfile.TarError, zipfile.BadZipFile, plistlib.InvalidFileException):
        sys.exit(f"{path} is not a package of the app")
    system = package_system(files)
    if system is None:
        sys.exit(f"{path} holds no program for Linux or Windows")
    if archive_problem:
        sys.exit(f"{path} {archive_problem}")
    if not isinstance(information, dict):
        sys.exit(f"{path} has an invalid Info.plist: expected a dictionary")
    if not information.get("SUFeedURL") or not information.get("SUPublicEDKey"):
        sys.exit(f"{path} was packed without --feed, so it could never be updated again")
    try:
        build = information["CFBundleVersion"]
        version = information["CFBundleShortVersionString"]
    except KeyError as error:
        sys.exit(f"{path} is missing {error.args[0]} in Info.plist")
    for field in ("CFBundleVersion", "CFBundleShortVersionString", "SUPublicEDKey", "SUFeedURL"):
        value = information[field]
        if not isinstance(value, str) or not value.strip():
            sys.exit(f"{path} has an invalid {field} in Info.plist: expected a nonempty string")
    return {
        "path": path,
        "system": system,
        "build": build,
        "version": version,
        "key": information["SUPublicEDKey"],
        "feed": information["SUFeedURL"],
    }


def check(packages):
    for name in ("build", "version", "key", "feed"):
        values = sorted({package[name] for package in packages})
        if len(values) != 1:
            sys.exit(f"the packages don't belong together: {name} is {' and '.join(values)}")
    systems = [package["system"] for package in packages]
    for system in systems:
        if systems.count(system) > 1:
            sys.exit(f"there is more than one package for {system}")
    names = [package["path"].name for package in packages]
    for name in names:
        if names.count(name) > 1:
            sys.exit(f"there is more than one package named {name}; use distinct names for the published archives")


def signer(*arguments):
    command = ["swift", str(SIGNER), *map(str, arguments)]
    try:
        result = subprocess.run(command, capture_output=True, encoding="utf-8")
    except OSError as error:
        sys.exit(f"cannot run {command[0]}: {error}")
    if result.returncode:
        sys.exit(result.stderr.strip() or f"{SIGNER.name} failed")
    return result.stdout.strip()


def feed(packages, address, notes, date=None):
    enclosures = []
    for package in packages:
        attributes = {
            "url": urllib.parse.urljoin(address, urllib.parse.quote(package["path"].name)),
            "length": package["path"].stat().st_size,
            "type": "application/octet-stream",
            "sparkle:os": package["system"],
            "sparkle:version": package["build"],
            "sparkle:shortVersionString": package["version"],
            "sparkle:edSignature": package["signature"],
        }
        enclosures.append("<enclosure " + " ".join(f"{name}={quoteattr(str(value))}" for name, value in attributes.items()) + "/>")
    first = packages[0]
    return FEED.format(
        title=escape(f"{first['version']} ({first['build']})"),
        notes=escape("<br>".join(escape(line) for line in notes.strip().splitlines())),
        date=date or email.utils.formatdate(localtime=False),
        enclosures="\n".join(enclosures),
    )


def download_folder(value: str) -> str:
    try:
        address = urllib.parse.urlsplit(value)
        if (value.startswith("https://") and address.hostname
                and not any(char in "?#" or char.isspace() for char in value)):
            # urlsplit проверяет номер порта только при чтении port.
            _ = address.port
            return value.rstrip("/") + "/"
    except ValueError:
        pass
    sys.exit("--address must name an https:// folder with a host and without a query or fragment")


def output_path(path, packages):
    output = path.resolve()
    if any(output == package.resolve() for package in packages):
        sys.exit("the feed output must not replace a package")
    if not output.parent.is_dir():
        sys.exit(f"the feed output directory {output.parent} does not exist or is not a directory")
    if output.exists():
        if not output.is_file():
            sys.exit(f"{path} is not a regular file")
        if not os.access(output, os.W_OK):
            sys.exit(f"{path} is not writable")
    return output


def main():
    parser = argparse.ArgumentParser(description="Sign the packages of one build and write the feed that updates the app on Linux and Windows. It uploads nothing")
    parser.add_argument("packages", type=Path, nargs="+", help="the archives from package.py --feed, one for each system")
    parser.add_argument("--key", type=Path, required=True, help="the private key file that buildbox/ed25519-sign.swift reads")
    parser.add_argument("--address", required=True, help="the https folder where the packages will lie")
    parser.add_argument("--notes", type=Path, help="a text file with what is new")
    parser.add_argument("--output", type=Path, default=Path("versions.xml"), help="the feed to write (versions.xml)")
    options = parser.parse_args()
    address = download_folder(options.address)
    packages = [read_package(path) for path in options.packages]
    check(packages)
    output = output_path(options.output, options.packages)
    if output == options.key.resolve():
        sys.exit("the feed output must not replace the signing key")
    if options.notes and output == options.notes.resolve():
        sys.exit("the feed output must not replace the release notes")
    try:
        notes = options.notes.read_text("utf-8") if options.notes else ""
    except (OSError, UnicodeError) as error:
        sys.exit(f"cannot read release notes {options.notes}: {error}")
    if signer("public", options.key) != packages[0]["key"]:
        sys.exit("the packages expect another key, so no app would accept this update")
    for package in packages:
        package["signature"] = signer("sign", package["path"], options.key)
    text = feed(packages, address, notes)
    with tempfile.TemporaryDirectory(prefix=".appcast-", dir=output.parent) as folder:
        staged = Path(folder) / output.name
        staged.write_text(text, "utf-8", newline="\n")
        signer("sign-feed", staged, options.key)
        if output.exists():
            shutil.copymode(output, staged)
        staged.replace(output)
    for package in packages:
        print(f"{package['system']}: {package['path'].name}")
    print(f"{options.output}: {packages[0]['version']} ({packages[0]['build']}), publish it last at {packages[0]['feed']}")


if __name__ == "__main__":
    main()
