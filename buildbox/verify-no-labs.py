#!/usr/bin/env python3

from concurrent.futures import ThreadPoolExecutor
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path


LAB_MARKERS = re.compile(
    rb"PerfLab|NetworkLab|EmojiPanelLab|GifPanelLab|ScreenCaptureLab|"
    rb"CallVideoLab|PeerCallLab|VideoPlayerLab|ChatNavigationLab|PeerMediaLab|"
    rb"UniqueGiftLab|StoryMorphLab|ChatListStoriesLab"
)
MACH_O_MAGICS = {
    bytes.fromhex(value)
    for value in ("feedface", "cefaedfe", "feedfacf", "cffaedfe", "cafebabe", "bebafeca", "cafebabf", "bfbafeca")
}


def lab_marker(path):
    with tempfile.TemporaryDirectory(prefix="telegram-lab-check-") as directory:
        binary = Path(directory) / "binary"
        subprocess.run(["xcrun", "strip", "-S", "-o", str(binary), str(path)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
        archs = subprocess.run(["xcrun", "lipo", "-archs", str(binary)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True, text=True).stdout.split()
        commands = [["xcrun", "nm", "-a", "-arch", arch, str(binary)] for arch in archs or ["all"]]
        commands.append(["/usr/bin/strings", "-a", str(binary)])
        outputs = [tempfile.TemporaryFile() for _ in commands]
        try:
            processes = [subprocess.Popen(command, stdout=output, stderr=subprocess.PIPE) for command, output in zip(commands, outputs)]
            for command, process in zip(commands, processes):
                _, errors = process.communicate()
                if process.returncode != 0:
                    raise subprocess.CalledProcessError(process.returncode, command, stderr=errors)
            for output in outputs:
                output.seek(0)
                for line in output:
                    match = LAB_MARKERS.search(line)
                    if match:
                        return match.group().decode("ascii")
        finally:
            for output in outputs:
                output.close()
    return None


def verify(app):
    if not app.is_dir():
        raise ValueError(f"app bundle does not exist: {app}")
    binaries = []
    for path in sorted(app.rglob("*")):
        if path.is_symlink():
            continue
        if LAB_MARKERS.search(os.fsencode(path.name)):
            raise ValueError(f"lab artifact in app bundle: {path}")
        if not path.is_file():
            continue
        with path.open("rb") as source:
            if source.read(4) not in MACH_O_MAGICS:
                continue
        binaries.append(path)
    if not binaries:
        raise ValueError(f"no Mach-O binaries found in {app}")
    with ThreadPoolExecutor(max_workers=max(1, min(len(binaries), os.cpu_count() or 1))) as executor:
        markers = list(executor.map(lab_marker, binaries))
    for path, marker in zip(binaries, markers):
        if marker:
            raise ValueError(f"lab code in {path}: {marker}")
    print(f"Lab exclusion verified: {len(binaries)} Mach-O binaries contain no lab symbols or launch markers")


if __name__ == "__main__":
    try:
        if len(sys.argv) != 2:
            raise ValueError("usage: verify-no-labs.py <app bundle>")
        verify(Path(sys.argv[1]))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"error: {error}")
