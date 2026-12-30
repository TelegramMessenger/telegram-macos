import filecmp
import os
import sys

if len(sys.argv) != 3:
    sys.stderr.write("usage: sync-unchanged-times.py <source directory> <destination directory>\n")
    sys.exit(2)
source, destination = sys.argv[1:3]
kept = 0
for line in sys.stdin:
    flags, _, name = line.rstrip("\n").partition(" ")
    if len(flags) < 5 or not flags.startswith(">f") or flags[3] != "." or flags[4] not in "tT" or not name:
        continue
    source_path = os.path.join(source, name)
    destination_path = os.path.join(destination, name)
    try:
        if os.path.islink(source_path) or not os.path.isfile(destination_path) or os.path.islink(destination_path):
            continue
        if not filecmp.cmp(source_path, destination_path, shallow=False):
            continue
        times = os.stat(destination_path)
        os.utime(source_path, ns=(times.st_atime_ns, times.st_mtime_ns), follow_symlinks=False)
        kept += 1
    except OSError:
        continue
print(f"source-sync: {kept} files the checkout rewrote with unchanged contents keep the build copy's timestamps")
