import glob
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

if len(sys.argv) != 5:
    sys.stderr.write("usage: sharedcore-relink.py <build log> <app> <dSYM directory> <list directory>\n")
    sys.exit(2)
log_path, app, dsym_dir, list_dir = sys.argv[1:5]
framework = os.path.join(app, "Contents/Frameworks/SharedCore.framework/Versions/A/SharedCore")
header = re.compile(r"^Ld (\S+/SharedCore-product-t\.build/Objects-normal/(\w+)/Binary/SharedCore) normal(?: (\w+))? ")
intermediates = re.compile(r"(/\S+/ArchiveIntermediates/[^/\s]+/IntermediateBuildFilesPath)/")


def fail(message):
    if "diagnose" in globals():
        diagnose()
    sys.exit(f"SharedCore relink: {message}")


def option_value(arguments, option):
    values = [arguments[i + 1] for i, argument in enumerate(arguments[:-1]) if argument == option]
    if len(values) != 1:
        fail(f"expected one {option} in the link command, found {len(values)}")
    return values[0]


try:
    with open(log_path, errors="replace") as log:
        lines = log.read().split("\n")
except OSError as error:
    sys.stderr.write(f"sharedcore-relink.py: {log_path}: {error.strerror}\n")
    sys.exit(2)

links = {}
for index, line in enumerate(lines):
    match = header.match(line)
    if not match:
        continue
    output, arch, variant_arch = match.groups()
    if variant_arch is not None and arch != variant_arch:
        fail(f"the link step names {arch} and {variant_arch}: {line}")
    if arch in links:
        fail(f"more than one SharedCore link step for {arch} in {log_path}")
    directory = None
    arguments = None
    for following in lines[index + 1:]:
        if following and not following.startswith(" "):
            break
        stripped = following.strip()
        if not stripped:
            continue
        words = shlex.split(stripped)
        if words[0] == "cd" and len(words) == 2:
            directory = words[1]
        elif os.path.basename(words[0]) in ("swiftc", "clang", "prelink-ld.sh", "prelink-ld++.sh"):
            arguments = words
            break
    if directory is None or arguments is None:
        fail(f"no cd and link command in the {arch} link step")
    target = option_value(arguments, "-target")
    if not target.startswith(f"{arch}-apple-macos"):
        fail(f"the {arch} link command targets {target}")
    if option_value(arguments, "-o") != output:
        fail(f"the {arch} link command writes {option_value(arguments, '-o')}, not {output}")
    links[arch] = (directory, arguments)

drivers = ("swiftc", "swift-frontend", "clang", "clang++", "ld", "prelink-ld.sh", "prelink-ld++.sh")
output_option = re.compile(r"\s-o\s+(\S*/SharedCore)(?:\s|$)")
library_flags = ("-emit-library", "-dynamiclib", "-shared")
for index, line in enumerate(lines):
    match = output_option.search(line)
    if not match:
        continue
    stripped = line.strip()
    try:
        words = shlex.split(stripped)
    except ValueError:
        continue
    if not words or os.path.basename(words[0]) not in drivers or not any(flag in words for flag in library_flags) or "-target" not in words:
        continue
    arch = option_value(words, "-target").split("-")[0]
    if arch in links:
        continue
    directory = None
    for previous in reversed(lines[max(0, index - 10):index]):
        previous_words = previous.strip().split(None, 1)
        if len(previous_words) == 2 and previous_words[0] == "cd":
            directory = shlex.split(previous_words[1])[0]
            break
    if directory is None:
        continue
    if not option_value(words, "-target").startswith(f"{arch}-apple-macos"):
        fail(f"the {arch} link command targets {option_value(words, '-target')}")
    step = next((previous for previous in reversed(lines[max(0, index - 10):index]) if previous and not previous.startswith(" ")), "")
    print(f"SharedCore relink: found the {arch} link command under an unrecognized step: {step[:200]}")
    links[arch] = (directory, words)


def diagnose():
    print("SharedCore relink diagnostics:", file=sys.stderr)
    mentions = [i for i, line in enumerate(lines) if "SharedCore" in line and (line.startswith(("Ld ", "Libtool ", "CreateUniversalBinary ", "SwiftDriver", "Link")) or " -o " in line or "-output " in line)]
    framework_mentions = sum(1 for line in lines if "SharedCore.framework" in line)
    print(f"  {len(mentions)} log lines look like SharedCore link steps, {framework_mentions} mention SharedCore.framework", file=sys.stderr)
    for i in mentions[:12]:
        for line in lines[max(0, i - 2):i + 3]:
            print("  | " + line[:400], file=sys.stderr)
        print("  ---", file=sys.stderr)


result = subprocess.run(["lipo", "-archs", framework], capture_output=True, text=True)
archs = result.stdout.split()
if result.returncode != 0 or not archs:
    fail(f"cannot read the architectures of {framework}")


def recorded_link(arch):
    roots = sorted({os.path.realpath(match.group(1)) for line in lines for match in intermediates.finditer(line) if os.path.isdir(match.group(1))})
    if len(roots) != 1:
        fail(f"no {arch} link step in the log and {len(roots)} archive intermediates folders in it")
    output = os.path.join(roots[0], f"SharedCore.build/Release/SharedCore-product-t.build/Objects-normal/{arch}/Binary/SharedCore")
    record = output + ".link-record"
    if not os.path.isfile(record):
        for candidate in sorted(glob.glob(os.path.join(roots[0], "**", "SharedCore.link-record"), recursive=True)):
            with open(candidate, "rb") as file:
                candidate_words = [word.decode() for word in file.read().split(b"\0")[:-1]]
            if "-target" in candidate_words and option_value(candidate_words[1:], "-target").startswith(f"{arch}-apple-macos"):
                record = candidate
                output = option_value(candidate_words[1:], "-o")
                break
    if not os.path.isfile(output) or not os.path.isfile(record) or os.path.getmtime(record) < os.path.getmtime(output):
        if os.path.isfile(output) and os.environ.get("SHAREDCORE_RELINK_REMOVE_STALE") == "1":
            for stale in sorted({path for name in archs for path in glob.glob(os.path.join(roots[0], f"SharedCore.build/Release/*/Objects-normal/{name}/Binary/SharedCore"))}):
                if os.path.isfile(stale):
                    os.remove(stale)
                    print(f"SharedCore relink: removed {stale} so the next archive links it again")
            sys.exit(3)
        if os.environ.get("SHAREDCORE_ALLOW_UNRELINKED") == "1":
            diagnose()
            print(f"SharedCore relink: WARNING no {arch} link step in the log and no link record {record}; SharedCore ships without the export list", file=sys.stderr)
            sys.exit(4)
        fail(f"no {arch} link step in the log and no link record {record} for the up-to-date {output}")
    with open(record, "rb") as file:
        words = [word.decode() for word in file.read().split(b"\0")[:-1]]
    if len(words) < 3 or os.path.basename(words[1]) not in ("prelink-ld.sh", "prelink-ld++.sh"):
        fail(f"the link record {record} does not start with a directory and the prelink wrapper")
    directory, arguments = words[0], words[1:]
    if not option_value(arguments, "-target").startswith(f"{arch}-apple-macos"):
        fail(f"the link record {record} targets {option_value(arguments, '-target')}")
    if os.path.realpath(option_value(arguments, "-o")) != os.path.realpath(output):
        fail(f"the link record {record} writes {option_value(arguments, '-o')}, not {output}")
    print(f"SharedCore relink: {arch} was not relinked in this build, replaying {record}")
    return directory, arguments


for arch in archs:
    if arch not in links:
        links[arch] = recorded_link(arch)
if sorted(archs) != sorted(links):
    fail(f"the framework has {sorted(archs)}, the log links {sorted(links)}")

work = tempfile.mkdtemp()
try:
    slices = []
    for arch in archs:
        directory, arguments = links[arch]
        exports = os.path.join(list_dir, f"sharedcore-exports-{arch}.txt")
        if not os.path.isfile(exports) or not os.path.getsize(exports):
            fail(f"missing or empty export list {exports}")
        relinked = os.path.join(work, f"SharedCore-{arch}")
        command = []
        skip = 0
        for i, argument in enumerate(arguments):
            if skip:
                skip -= 1
                continue
            if argument == "-o":
                command += ["-o", relinked]
                skip = 1
            elif argument == "-Xlinker" and i + 1 < len(arguments) and arguments[i + 1] == "-dependency_info":
                skip = 3
            else:
                command.append(argument)
        command += ["-Xlinker", "-exported_symbols_list", "-Xlinker", exports]
        link = subprocess.run(command, cwd=directory, capture_output=True, text=True)
        if link.returncode != 0 or not os.path.isfile(relinked):
            sys.stderr.write(link.stdout + link.stderr)
            fail(f"the {arch} link failed")
        slices.append(relinked)

    universal = os.path.join(work, "SharedCore")
    subprocess.run(["lipo", "-create", *slices, "-output", universal], check=True)
    dsym = os.path.join(work, "SharedCore.framework.dSYM")
    subprocess.run(["dsymutil", universal, "-o", dsym], check=True)
    subprocess.run(["strip", "-x", "-S", "-T", "-D", universal], check=True)

    def uuids(path):
        output = subprocess.run(["dwarfdump", "--uuid", path], capture_output=True, text=True, check=True).stdout.split()
        return {output[i + 1] for i, word in enumerate(output) if word == "UUID:"}

    if not uuids(universal) or uuids(universal) != uuids(dsym):
        fail(f"framework UUIDs {sorted(uuids(universal))} do not match the dSYM {sorted(uuids(dsym))}")

    final_dsym = os.path.join(dsym_dir, "SharedCore.framework.dSYM")
    shutil.rmtree(final_dsym, ignore_errors=True)
    shutil.copytree(dsym, final_dsym)
    shutil.copyfile(universal, framework)
finally:
    shutil.rmtree(work, ignore_errors=True)
print(f"SharedCore relinked with the export list: {', '.join(archs)}")
