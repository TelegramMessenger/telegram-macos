import argparse
import hashlib
import json
import runpy
import shutil
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

root = Path(__file__).resolve().parent
official = root / "OfficialSkins"
official_inputs_list = root / "OfficialSkins.inputs.xcfilelist"
loom = root.parent / "tools/loom/loom"
info_plist = root.parent / "Telegram-Mac/Info.plist"
contracts_file = root.parent / "packages/LoomTelegram/Sources/LoomTelegram/Resources/contracts.json"
parts = ("manifest.json", "theme.json", "style.json", "palette.json")
variant_parts = ("theme", "style", "palette")
platforms = ("macos", "ios", "android", "linux", "windows", "web")
form_factors = ("desktop", "mobile")
targets = set(platforms) | set(form_factors)
palette_groups = {"loom": None, "native": "palette"}
sides = ("day", "night")
maximum_line = 200


def form_factor(platform):
    return "mobile" if platform in ("ios", "android") else "desktop"


def declared_platforms(manifest):
    if "platforms" in manifest:
        value = manifest["platforms"]
        if not isinstance(value, list) or not value or any(not isinstance(item, str) or item not in platforms for item in value) or len(set(value)) != len(value):
            raise ValueError(f"manifest.platforms must list unique platforms from {', '.join(platforms)}")
        return list(value)
    single = manifest.get("platform", "macos")
    if single == "any":
        return list(platforms)
    if single not in platforms:
        raise ValueError(f"manifest.platform must be one of {', '.join(platforms)} or any")
    return [single]


def variant_file(name):
    if not name.endswith(".json") or "@" not in name:
        return None
    part, target = name[:-5].split("@", 1)
    if part not in variant_parts:
        return None
    if target not in targets:
        raise ValueError(f"unknown platform variant @{target} in {name}")
    return part, target


def variant_directory(name):
    if "@" not in name:
        return None
    prefix, target = name.split("@", 1)
    if prefix not in ("components", "icons"):
        return None
    if target not in targets:
        raise ValueError(f"unknown platform variant @{target} in {name}")
    return prefix, target


read_contracts = runpy.run_path(str(root.parent / "tools/skins/contracts.py"))["read_contracts"]


def contract_versions():
    return {name: entry["version"] for name, entry in read_contracts(contracts_file).items()}


def is_split(folder):
    return (folder / "manifest.json").exists()


def is_skin(folder):
    return folder.is_dir() and ((folder / "manifest.json").exists() or (folder / "skin.json").exists())


def read_json(path):
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as error:
        raise ValueError(f"{path}: {error}")
    if not isinstance(value, dict):
        raise ValueError(f"{path}: expected a JSON object")
    return value


def sources(folder):
    groups = {}
    for kind, directory in [("screens", folder), ("replacements", folder / "replacements"), ("components", folder / "components")]:
        files = {path.stem: path for path in sorted(directory.glob("*.loom"))
                 if not path.name.endswith((".test.loom", ".mock.loom"))}
        if files:
            groups[kind] = files
    return groups


def variant_sources(folder):
    result = {}
    for entry in sorted(folder.iterdir()):
        if not entry.is_dir():
            continue
        parsed = variant_directory(entry.name)
        if not parsed:
            continue
        kind, target = parsed
        suffix = "*.loom" if kind == "components" else "*.svg"
        files = {path.stem: path for path in sorted(entry.glob(suffix))
                 if kind != "components" or not path.name.endswith((".test.loom", ".mock.loom"))}
        if files:
            result.setdefault(target, {})[kind] = files
    return result


def apply_palette(path, style):
    for group, colors in read_json(path).items():
        if group not in palette_groups or not isinstance(colors, dict):
            raise ValueError(f"{path}: use the groups {', '.join(palette_groups)}")
        target = style.setdefault(palette_groups[group], {}) if palette_groups[group] else style
        for color, pair in colors.items():
            if not isinstance(pair, dict) or not set(pair) <= set(sides):
                raise ValueError(f"{path}: {group}.{color} needs day and night values")
            for side in sides:
                if side in pair:
                    target.setdefault(side, {})[color] = pair[side]


def assemble(folder):
    if (folder / "skin.json").exists():
        if any((folder / name).exists() for name in parts):
            raise ValueError(f"{folder}: keep either skin.json or {', '.join(parts)}")
        return read_json(folder / "skin.json"), False
    manifest = read_json(folder / "manifest.json")
    package = {}
    if "formatVersion" in manifest:
        package["formatVersion"] = manifest.pop("formatVersion")
    package["manifest"] = manifest
    if (folder / "theme.json").exists():
        theme = read_json(folder / "theme.json")
        if "slots" in theme:
            package["slots"] = theme.pop("slots")
        if theme:
            package["theme"] = theme
    if (folder / "style.json").exists():
        package["style"] = read_json(folder / "style.json")
    if (folder / "palette.json").exists():
        style = package.setdefault("style", {})
        apply_palette(folder / "palette.json", style)
    variant_files = {}
    for entry in sorted(folder.iterdir()):
        if entry.is_file():
            parsed = variant_file(entry.name)
            if parsed:
                variant_files.setdefault(parsed[1], {})[parsed[0]] = entry
    variants = {}
    for target, mapping in sorted(variant_files.items()):
        entry = {}
        if "theme" in mapping:
            theme = read_json(mapping["theme"])
            if "slots" in theme:
                entry["slots"] = theme.pop("slots")
            if theme:
                entry["theme"] = theme
        if "style" in mapping:
            entry["style"] = read_json(mapping["style"])
        if "palette" in mapping:
            style = entry.setdefault("style", {})
            apply_palette(mapping["palette"], style)
        if entry:
            variants[target] = entry
    if variants:
        package["variants"] = variants
    return package, True


def pack(folder):
    package, split = assemble(folder)
    files = sources(folder)
    for kind, paths in files.items():
        package[kind] = {**package.get(kind, {}), **{name: path.read_text(encoding="utf-8") for name, path in paths.items()}}
    component_names = set(files.get("components", {}))
    v_sources = variant_sources(folder)
    if v_sources:
        variants = dict(package.get("variants", {}))
        for target, kinds in sorted(v_sources.items()):
            entry = dict(variants.get(target, {}))
            for kind, paths in kinds.items():
                entry[kind] = {**entry.get(kind, {}), **{name: path.read_text(encoding="utf-8") for name, path in paths.items()}}
                if kind == "components":
                    component_names.update(paths)
            variants[target] = entry
        package["variants"] = variants
    if split and component_names:
        versions = contract_versions()
        manifest = package["manifest"]
        derived = {name: versions[name] for name in sorted(component_names) if name in versions}
        if derived or "contracts" in manifest:
            manifest["contracts"] = {**derived, **manifest.get("contracts", {})}
    icons = {path.stem: path.read_text(encoding="utf-8") for path in sorted((folder / "icons").glob("*.svg"))}
    if icons:
        package["icons"] = {**package.get("icons", {}), **icons}
    if list(folder.rglob("*.loomb")):
        raise ValueError("Skins contain source only")
    return (json.dumps(package, ensure_ascii=False, indent=2, sort_keys=True) + "\n").encode()


def package(folder):
    return json.loads(pack(folder))


def scan(text, comments=None):
    depths = []
    depth = 0
    index = 0
    line_start = True
    length = len(text)

    def skip_string(position):
        if text.startswith('"""', position):
            end = text.find('"""', position + 3)
            return length if end < 0 else end + 3
        position += 1
        while position < length and text[position] not in '"\n':
            if text.startswith("\\(", position):
                position = skip_code(position + 2, ")")
            elif text[position] == "\\":
                position += 2
            else:
                position += 1
        return position + 1

    def skip_code(position, closer):
        level = 0
        while position < length:
            character = text[position]
            if character == '"':
                position = skip_string(position)
                continue
            if character in "([{":
                level += 1
            elif character in ")]}":
                if level == 0 and character == closer:
                    return position + 1
                level -= 1
            position += 1
        return position

    while index < length:
        if line_start:
            depths.append(depth)
            line_start = False
        character = text[index]
        if character == "\n":
            line_start = True
            index += 1
        elif text.startswith("//", index):
            start = index
            end = text.find("\n", index)
            index = length if end < 0 else end
            if comments is not None:
                comments.append((start, index))
        elif text.startswith("/*", index):
            start = index
            end = text.find("*/", index + 2)
            index = length if end < 0 else end + 2
            if comments is not None:
                comments.append((start, index))
            newlines = text.count("\n", start, index)
            depths.extend([None] * newlines)
            if newlines and end >= 0:
                eol = text.find("\n", index)
                if text[index:length if eol < 0 else eol].strip():
                    depths[-1] = depth
        elif character == '"':
            start = index
            index = skip_string(index)
            line_start = False
            depths.extend([None] * text.count("\n", start, index - 1))
        else:
            if character in "([{":
                depth += 1
            elif character in ")]}":
                depth -= 1
            index += 1
    return depths


def after_comment(line):
    code = line.lstrip("\0")
    return code.lstrip(" ") if len(code) < len(line) else code


def format_problems(path, text, component):
    problems = []
    lines = text.split("\n")
    if "\r" in text:
        problems.append("use LF line endings")
    if "\t" in text:
        problems.append("indent with spaces, not tabs")
    if not text.endswith("\n") or text.endswith("\n\n"):
        problems.append("end the file with exactly one newline")
    if text.startswith("\n"):
        problems.append("remove the leading blank line")
    if "\n\n\n" in text:
        problems.append("keep at most one blank line in a row")
    trailing = [number for number, line in enumerate(lines, 1) if line != line.rstrip()]
    if trailing:
        problems.append(f"remove trailing whitespace on line {trailing[0]}")
    body = text.rstrip("\n")
    if len(body) > maximum_line and "\n" not in body:
        problems.append(f"split the {len(body)}-character one-line source over several lines")
    comments = []
    depths = scan(text, comments)
    for number, (line, depth) in enumerate(zip(lines, depths), 1):
        stripped = line.lstrip(" ")
        if not stripped or depth is None:
            continue
        expected = depth - (1 if stripped[0] in ")]}" else 0)
        if len(line) - len(stripped) < 4 * expected:
            problems.append(f"indent line {number} by at least {4 * expected} spaces")
            break
    if component:
        code = list(text)
        for start, end in comments:
            code[start:end] = [character if character == "\n" else "\0" for character in text[start:end]]
        code_lines = "".join(code).split("\n")
        declarations = [
            line
            for line in (after_comment(code_line).replace("\0", " ") for code_line, depth in zip(code_lines, depths) if depth == 0)
            if line.strip() and line[0] not in ")]}"
        ]
        names = [match.group(1) for line in declarations for match in [re.match(r"component\s+(\w+)\s*\(", line)] if match]
        if names != [path.stem] or len(declarations) != 1:
            problems.append(f"declare exactly one component named {path.stem}")
    return [f"{path}: {problem}" for problem in problems]


def component_signature(text):
    comments = []
    scan(text, comments)
    code = list(text)
    for start, end in comments:
        code[start:end] = ["\n" if ch == "\n" else " " for ch in text[start:end]]
    cleaned = "".join(code)
    depth = 0
    in_string = False
    index = 0
    while index < len(cleaned):
        ch = cleaned[index]
        if ch == '"':
            in_string = not in_string
        elif in_string and ch == "\\":
            index += 2
            continue
        elif not in_string:
            if ch in "([":
                depth += 1
            elif ch in ")]":
                depth -= 1
            elif ch == "{" and depth == 0:
                return " ".join(cleaned[:index].split())
        index += 1
    return None


def check(folder):
    assembled, _ = assemble(folder)
    declared_platforms(assembled.get("manifest", {}))
    contract_versions()
    problems = []
    signatures = {}
    for kind, paths in sources(folder).items():
        for name, path in paths.items():
            text = path.read_text(encoding="utf-8")
            problems += format_problems(path, text, kind == "components")
            if kind == "components":
                sig = component_signature(text)
                if sig:
                    signatures[name] = ("base", sig)
    for target, kinds in sorted(variant_sources(folder).items()):
        for name, path in kinds.get("components", {}).items():
            text = path.read_text(encoding="utf-8")
            problems += format_problems(path, text, True)
            sig = component_signature(text)
            if name in signatures and sig != signatures[name][1]:
                problems.append(f"{path}: contract {name} signature differs from {signatures[name][0]}")
            elif sig:
                signatures[name] = (target, sig)
    return problems


def app_build():
    return str(plistlib.loads(info_plist.read_bytes())["CFBundleVersion"])


def distinct_platforms(folder):
    data = package(folder)
    supported = declared_platforms(data.get("manifest", {}))
    variants = data.get("variants", {})
    seen = set()
    chosen = []
    for item in supported:
        key = (form_factor(item) if form_factor(item) in variants else "", item if item in variants else "")
        if key not in seen:
            seen.add(key)
            chosen.append(item)
    return chosen or supported[:1]


def test_contracts(folder=None, *, platform=None, environment=None):
    env = dict(os.environ if environment is None else environment, LOOM_SKIN_STRICT="1", LOOM_LOCALE="en_US", LOOM_TIMEZONE="UTC")
    env.pop("LOOM_SKIN_SOURCE", None)
    env.pop("LOOM_SKIN_PROTECTED", None)
    env.pop("LOOM_SKIN_PLATFORM", None)
    if folder:
        env["LOOM_SKIN_SOURCE"] = str(folder.resolve())
    if platform:
        env["LOOM_SKIN_PLATFORM"] = platform
    skin = folder.name if folder else "builtin"
    label = f"{skin}[{platform}]" if platform else skin
    check = subprocess.run([str(loom), "contract-test", "--json"], env=env, cwd=root.parent, capture_output=True, text=True)
    try:
        report = json.loads(check.stdout)
    except ValueError:
        return [f"{label}: contract runner exited {check.returncode} {(check.stderr or check.stdout)[-1024:]}"]
    if check.returncode or not report.get("passed"):
        return [f"{label}: contract check failed {str(report.get('failures') or report)[:2000]}"]
    limits = json.loads((root.parent / "tools/skins/contract-coverage.json").read_text())
    expected = limits.get(skin, limits["builtin"])
    gaps = {name: sorted(set(messages) - set(expected.get(name, []))) for name, messages in report["conditional"].items()}
    failures = [f"{label}: {name}: {issue}" for name, issues in gaps.items() for issue in issues]
    if report["checked"] != len(contract_versions()):
        failures.append(f"{label}: incomplete sample catalog")
    return failures


def validate(folders):
    environment = dict(os.environ, LOOM_CLI_NO_BUILD="1")
    environment.pop("LOOM_BIN", None)
    officials = official_folders()
    names = {folder.resolve() for folder in officials}
    problems = []
    with tempfile.TemporaryDirectory() as scratch:
        directory = Path(scratch)
        for folder in officials + [folder for folder in folders if folder.resolve() not in names]:
            (directory / (folder.name + ".tgskin")).write_bytes(pack(folder))
        for folder in folders:
            command = [str(loom), "skin-check", str(directory / (folder.name + ".tgskin")), "--build", app_build()]
            if folder.resolve() not in names:
                command.append("--user")
            result = subprocess.run(command, env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if result.returncode:
                lines = [line for line in result.stdout.splitlines() if line.strip()] or [f"loom skin-check exited with {result.returncode}"]
                problems += [f"{folder}: {line}" for line in lines]
            else:
                for target in distinct_platforms(folder):
                    problems += test_contracts(folder, platform=target, environment=environment)
    return problems


def publish(output, data):
    output.parent.mkdir(parents=True, exist_ok=True)
    stream = tempfile.NamedTemporaryFile(dir=output.parent, delete=False)
    path = Path(stream.name)
    try:
        with stream:
            stream.write(data)
        path.chmod(0o644)
        os.replace(path, output)
    finally:
        path.unlink(missing_ok=True)


def refresh(output, data):
    if output.exists() and output.read_bytes() == data:
        return False
    publish(output, data)
    output.with_name(output.name + ".sig").unlink(missing_ok=True)
    return True


def official_folders():
    return [folder for folder in sorted(root.iterdir()) if is_skin(folder)]


def official_input_paths():
    repo = root.parent
    paths = [
        root / "pack.py",
        repo / "tools/skins/contracts.py",
        info_plist,
        contracts_file,
    ]
    for folder in official_folders():
        for name in ("skin.json", *parts):
            candidate = folder / name
            if candidate.exists():
                paths.append(candidate)
        for entry in sorted(folder.iterdir()):
            if entry.is_file() and variant_file(entry.name):
                paths.append(entry)
        for group in sources(folder).values():
            paths.extend(group.values())
        for kinds in variant_sources(folder).values():
            for group in kinds.values():
                paths.extend(group.values())
        paths.extend(sorted((folder / "icons").glob("*.svg")))
    return sorted({"$(SRCROOT)/" + path.relative_to(repo).as_posix() for path in paths})


def official_inputs_text():
    return "\n".join(official_input_paths()) + "\n"


def pack_official(directory):
    folders = official_folders()
    for folder in folders:
        refresh(directory / (folder.name + ".tgskin"), pack(folder))
    names = {folder.name + ".tgskin" for folder in folders}
    for stale in directory.glob("*.tgskin*"):
        if stale.name.removesuffix(".sig") not in names:
            stale.unlink()


def tool_environment():
    kept = ("HOME", "TMPDIR", "USER", "LOGNAME", "DEVELOPER_DIR")
    environment = {name: os.environ[name] for name in kept if name in os.environ}
    environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
    environment["LOOM_CLI_NO_BUILD"] = "1"
    return environment


def compile_official(directory, cache):
    environment = tool_environment()
    try:
        binary = subprocess.run([str(loom), "--print-bin-path"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, check=True,
                                env=environment).stdout.strip()
    except (OSError, subprocess.CalledProcessError) as error:
        reason = (getattr(error, "stderr", None) or str(error)).strip()
        print(f"warning: official skins are not precompiled, so a launch without a skin cache compiles the skin: {reason}", flush=True)
        for stale in directory.glob("*.compiled"):
            stale.unlink()
        return
    build = app_build()
    cache.mkdir(parents=True, exist_ok=True)
    tool = f"{binary}:{os.stat(binary).st_mtime_ns}:{build}"
    inputs = hashlib.sha256(tool.encode())
    for archive in sorted(directory.glob("*.tgskin")):
        inputs.update(archive.name.encode() + hashlib.sha256(archive.read_bytes()).digest())
    key = inputs.hexdigest()
    wanted = set()
    for folder in official_folders():
        if assemble(folder)[0].get("manifest", {}).get("abstract"):
            continue
        name = folder.name + ".compiled"
        cached = cache / name
        stamp = cache / (name + ".key")
        if not cached.exists() or not stamp.exists() or stamp.read_text() != key:
            with tempfile.TemporaryDirectory(dir=cache) as staging:
                emitted = Path(staging) / name
                command = [binary, "skin-check", str(directory / (folder.name + ".tgskin")), "--build", build, "--emit", str(emitted)]
                result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=environment)
                refused = any(line.startswith(f"{folder.name}: refused:") for line in result.stdout.splitlines())
                if not emitted.is_file() or result.returncode not in (0, 1) or (result.returncode and refused):
                    print(f"warning: {folder.name} is not precompiled: {result.stdout.strip()}", flush=True)
                    continue
                stamp.unlink(missing_ok=True)
                emitted.replace(cached)
                stamp.write_text(key)
        shutil.copyfile(cached, directory / name)
        wanted.add(name)
    for stale in directory.glob("*.compiled"):
        if stale.name not in wanted:
            stale.unlink()


def watch(folder, output):
    previous = None
    last_error = None
    while True:
        try:
            data = pack(folder)
            last_error = None
            if data != previous:
                publish(output, data)
                output.with_name(output.name + ".sig").unlink(missing_ok=True)
                previous = data
                print(f"Updated {output}", flush=True)
        except (OSError, ValueError) as error:
            if str(error) != last_error:
                last_error = str(error)
                print(error, flush=True)
        time.sleep(0.5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("folder", type=Path, nargs="?")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--check", action="store_true")
    modes.add_argument("--watch", action="store_true")
    parser.add_argument("--official", action="store_true")
    parser.add_argument("--write-inputs", action="store_true")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--compiled", type=Path, metavar="CACHE")
    args = parser.parse_args()
    if args.official == (args.folder is not None):
        parser.error("pass a skin folder or --official")
    try:
        if args.official:
            if args.write_inputs:
                publish(official_inputs_list, official_inputs_text().encode())
                raise SystemExit(0)
            if args.check:
                problems = [problem for folder in official_folders() for problem in check(folder)]
                if not official_inputs_list.exists() or official_inputs_list.read_text(encoding="utf-8") != official_inputs_text():
                    problems.append("skins/OfficialSkins.inputs.xcfilelist is out of date; run python3 -B skins/pack.py --official --write-inputs")
                problems = problems or validate(official_folders())
                if problems:
                    raise SystemExit("\n".join(problems))
            else:
                pack_official(args.output or official)
                if args.compiled:
                    compile_official(args.output or official, args.compiled)
            raise SystemExit(0)
        output = args.output or official / (args.folder.name + ".tgskin")
        if args.watch:
            try:
                watch(args.folder, output)
            except KeyboardInterrupt:
                raise SystemExit(0)
        if args.check:
            problems = check(args.folder)
            if args.output and (not args.output.exists() or args.output.read_bytes() != pack(args.folder)):
                problems.append(f"Repack {args.folder}")
            problems = problems or validate([args.folder])
            if problems:
                raise SystemExit("\n".join(problems))
        elif str(output) == "-":
            sys.stdout.buffer.write(pack(args.folder))
        else:
            publish(output, pack(args.folder))
    except ValueError as error:
        print(error, file=sys.stderr)
        raise SystemExit(1)
