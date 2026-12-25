import argparse
import hashlib
import json
import os
import platform
import plistlib
import re
import runpy
import shutil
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
prelude_file = root.parent / "packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom"
parts = ("manifest.json", "theme.json", "style.json", "palette.json")
palette_groups = {"loom": None, "native": "palette"}
sides = ("day", "night")
maximum_line = 200
MAX_EXTENDS_CHAIN = 10
TOKEN_DEFAULTS = {
    "pageInset": 20, "rowInset": 14, "headerInset": 34, "sectionGap": 20,
    "listRowHeight": 40, "cardCornerRadius": 20, "pickerRowHeight": 42,
    "pickerRowPhoto": 32, "pickerRowInset": 10, "menuIconGap": 6,
    "tooltipPadH": 12, "tooltipPadV": 6, "profileCardWidth": 674,
    "profileCardRadius": 26,
}
FIXED_TOKENS = {
    "tooltipGap": 4, "tooltipEdge": 10, "modalHeaderHeight": 56, "modalFooterHeight": 60,
    "alertWidth": 280, "alertOptionsWidth": 350, "profileValueLeading": 14,
    "profileValueSize": 0, "profileColoredBody": 1, "profileCompactHeader": 0,
    "profileAvatarSize": 120, "profileMediaList": 0, "profileFieldLayout": 0,
    "profileGiftGlass": 1, "walletCardFlight": 0, "giftDetailWidth": 0,
    "modalCloseTrailing": 0, "toastMeasureInWindow": 0, "chatStackBack": 0,
    "messageMenuLayout": 0, "compactPlayer": 0, "chatDateCalendar": 0,
    "datePillFullWidth": 0, "folderSettingsLayout": 0, "proxySettingsLayout": 0,
    "languagePackLayout": 0, "accountInfoLayout": 0, "dataStorageLayout": 0,
    "notificationSettingsLayout": 0, "mediaSendDialog": 0,
}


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
        for group, colors in read_json(folder / "palette.json").items():
            if group not in palette_groups or not isinstance(colors, dict):
                raise ValueError(f"{folder / 'palette.json'}: use the groups {', '.join(palette_groups)}")
            target = style.setdefault(palette_groups[group], {}) if palette_groups[group] else style
            for color, pair in colors.items():
                if not isinstance(pair, dict) or not set(pair) <= set(sides):
                    raise ValueError(f"{folder / 'palette.json'}: {group}.{color} needs day and night values")
                for side in sides:
                    if side in pair:
                        target.setdefault(side, {})[color] = pair[side]
    return package, True


def pack(folder):
    package, split = assemble(folder)
    files = sources(folder)
    for kind, paths in files.items():
        package[kind] = {**package.get(kind, {}), **{name: path.read_text(encoding="utf-8") for name, path in paths.items()}}
    if split and "components" in files:
        versions = contract_versions()
        manifest = package["manifest"]
        derived = {name: versions[name] for name in files["components"] if name in versions}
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


def check(folder):
    assemble(folder)
    contract_versions()
    problems = []
    for kind, paths in sources(folder).items():
        for path in paths.values():
            problems += format_problems(path, path.read_text(encoding="utf-8"), kind == "components")
    return problems


def app_build():
    return str(plistlib.loads(info_plist.read_bytes())["CFBundleVersion"])


def use_desktop_runner(env):
    return not platform.mac_ver()[0] and not env.get("LOOM_BIN")


def desktop_runner(env):
    configured = env.get("LOOM_DESKTOP_BIN")
    if configured:
        path = Path(configured)
        return path if path.is_file() and os.access(path, os.X_OK) else None
    names = ("LoomDesktop.exe", "LoomDesktop") if sys.platform == "win32" else ("LoomDesktop",)
    for build in ("release", "debug"):
        for name in names:
            candidate = root.parent / "packages/Loom/Devkit/desktop/.build" / build / name
            if candidate.is_file() and os.access(candidate, os.X_OK):
                return candidate
    for name in names:
        found = shutil.which(name)
        if found:
            return Path(found)
    return None


def _bar_fade_literals():
    alphas = []
    for index in range(33):
        t = index / 32.0
        alphas.append(0.6 * (1.0 - t * t * t * (t * (t * 6.0 - 15.0) + 10.0)))
    colors = "[" + ", ".join(f"color(.background, opacity: {alpha})" for alpha in [0.6, *alphas]) + "]"
    stops = "[0.0, " + ", ".join(str(0.4 + 0.6 * index / 32.0) for index in range(33)) + "]"
    return colors, stops


def assemble_prelude(source_file=None):
    path = Path(source_file or prelude_file)
    core = path.read_text(encoding="utf-8").replace("\r\n", "\n")
    families_dir = path.parent / "families"
    if "//@family " not in core and families_dir.is_dir():
        parts_list = [core]
        for family in sorted(families_dir.glob("*.loom")):
            body = family.read_text(encoding="utf-8").replace("\r\n", "\n")
            parts_list.append(f"//@family {family.stem}\n{body}")
        core = "\n".join(parts_list)
    if "{{barFadeColors}}" in core or "{{barFadeStops}}" in core:
        colors, stops = _bar_fade_literals()
        core = core.replace("{{barFadeColors}}", colors).replace("{{barFadeStops}}", stops)
    return core


def style_prelude(text, tokens):
    if not tokens:
        return text
    density = min(125, max(80, tokens.get("density", 100)))
    merged = {**TOKEN_DEFAULTS, **FIXED_TOKENS}
    for name, default in merged.items():
        if name in TOKEN_DEFAULTS:
            adjusted = tokens.get(name, (default * density + 50) // 100)
        else:
            adjusted = tokens.get(name, default)
        if adjusted != default:
            text = text.replace(f"let {name} = {default}\n", f"let {name} = {adjusted}\n")
    if "infoInset" in tokens:
        text = text.replace("let infoInset = pageInset\n", f"let infoInset = {tokens['infoInset']}\n")
    return text


def replace_component(text, name, replacement):
    pattern = re.compile(rf"^[ \t]*component\s+{re.escape(name)}\s*\(", re.MULTILINE)
    match = pattern.search(text)
    if match is None:
        return text.rstrip("\n") + "\n\n" + replacement.strip() + "\n"
    index = match.start()
    length = len(text)
    depth = 0
    seen_brace = False
    while index < length:
        ch = text[index]
        if text.startswith("//", index):
            end = text.find("\n", index)
            index = length if end < 0 else end + 1
            continue
        if text.startswith("/*", index):
            end = text.find("*/", index + 2)
            index = length if end < 0 else end + 2
            continue
        if ch == '"':
            if text.startswith('"""', index):
                end = text.find('"""', index + 3)
                index = length if end < 0 else end + 3
            else:
                index += 1
                while index < length and text[index] not in '"\n':
                    index += 2 if text[index] == "\\" else 1
                index += 1
            continue
        if ch == "{":
            depth += 1
            seen_brace = True
        elif ch == "}":
            depth -= 1
            if seen_brace and depth == 0:
                end = index + 1
                if end < length and text[end] == "\n":
                    end += 1
                return text[:match.start()] + replacement.rstrip("\n") + "\n" + text[end:]
        index += 1
    return text.rstrip("\n") + "\n\n" + replacement.strip() + "\n"


def skin_chain(folder):
    folder = Path(folder)
    if not is_skin(folder):
        raise ValueError(f"{folder}: missing manifest.json or skin.json")
    layers = []
    seen = set()
    current = folder
    while current is not None:
        if len(layers) >= MAX_EXTENDS_CHAIN:
            raise ValueError(f"The extends chain of {folder.name} is longer than {MAX_EXTENDS_CHAIN}")
        if not is_skin(current):
            raise ValueError(f"{folder.name}: missing parent skin {current.name}")
        pkg = package(current)
        manifest = pkg.get("manifest") if isinstance(pkg.get("manifest"), dict) else None
        skin_id = manifest.get("id") if manifest else None
        if not isinstance(skin_id, str) or not skin_id:
            raise ValueError(f"{current}: missing manifest id")
        if skin_id in seen:
            raise ValueError(f"The extends chain of {folder.name} has a cycle at {skin_id}")
        seen.add(skin_id)
        layers.insert(0, (skin_id, pkg))
        parent = manifest.get("extends")
        if parent is None:
            current = None
        elif isinstance(parent, str) and parent:
            current = current.parent / parent
        else:
            raise ValueError(f"{current}: invalid extends value")
    return layers


def compose_prelude(folder, *, protected=False, official=True, prelude=None, contracts=None):
    layers = skin_chain(folder)
    registry = read_contracts(contracts or contracts_file)
    tokens = {}
    for _, pkg in layers:
        layer_tokens = (pkg.get("style") or {}).get("tokens")
        if isinstance(layer_tokens, dict):
            for key, value in layer_tokens.items():
                if isinstance(value, int) and not isinstance(value, bool):
                    tokens[key] = value
    text = style_prelude(assemble_prelude(prelude or prelude_file), tokens)
    for _, pkg in layers:
        components = pkg.get("components")
        if not isinstance(components, dict):
            continue
        for name, source in sorted(components.items()):
            entry = registry.get(name)
            if entry is not None:
                if protected and not official and entry.get("protected", False):
                    continue
                target = entry.get("component", name)
                if target != name:
                    source = re.sub(rf"^\s*component\s+{re.escape(name)}\b", f"component {target}", source, count=1)
            else:
                target = name
            text = replace_component(text, target, source)
    return text, [skin_id for skin_id, _ in layers]


def test_contracts(folder=None, *, environment=None):
    env = dict(os.environ if environment is None else environment, LOOM_SKIN_STRICT="1", LOOM_LOCALE="en_US", LOOM_TIMEZONE="UTC")
    env.pop("LOOM_SKIN_SOURCE", None)
    env.pop("LOOM_SKIN_PROTECTED", None)
    if folder:
        env["LOOM_SKIN_SOURCE"] = str(folder.resolve())
    skin = folder.name if folder else "builtin"
    with tempfile.TemporaryDirectory() as scratch:
        if use_desktop_runner(env):
            runner = desktop_runner(env)
            if runner is None:
                return [f"{skin}: LoomDesktop runner is unavailable (set LOOM_DESKTOP_BIN or build LoomDesktop)"]
            if folder is None:
                command = [str(runner), "--contract-test", str(contracts_file), "--prelude", str(prelude_file)]
            else:
                try:
                    composed, _ = compose_prelude(folder)
                except (OSError, ValueError) as error:
                    return [f"{skin}: {error}"]
                composed_path = Path(scratch) / f"{skin}.prelude.loom"
                composed_path.write_text(composed, encoding="utf-8")
                command = [
                    str(runner), "--contract-test", str(contracts_file),
                    "--prelude", str(composed_path), "--reference", str(prelude_file),
                ]
        else:
            command = [str(loom), "contract-test", "--json"]
        check = subprocess.run(command, env=env, cwd=root.parent, capture_output=True, text=True)
    try:
        report = json.loads(check.stdout)
    except ValueError:
        return [f"{skin}: contract runner exited {check.returncode} {(check.stderr or check.stdout)[-1024:]}"]
    if check.returncode or not report.get("passed"):
        return [f"{skin}: contract check failed {str(report.get('failures') or report)[:2000]}"]
    limits = json.loads((root.parent / "tools/skins/contract-coverage.json").read_text())
    expected = limits.get(skin, limits["builtin"])
    gaps = {name: sorted(set(messages) - set(expected.get(name, []))) for name, messages in report["conditional"].items()}
    failures = [f"{skin}: {name}: {issue}" for name, issues in gaps.items() for issue in issues]
    if report["checked"] != len(contract_versions()):
        failures.append(f"{skin}: incomplete sample catalog")
    return failures


def validate(folders, *, environment=None):
    source_env = os.environ if environment is None else environment
    use_desktop = use_desktop_runner(source_env)
    env = dict(source_env, LOOM_CLI_NO_BUILD="1")
    env.pop("LOOM_BIN", None)
    officials = official_folders()
    names = {folder.resolve() for folder in officials}
    problems = []
    if use_desktop:
        for folder in folders:
            try:
                pack(folder)
                skin_chain(folder)
            except (OSError, ValueError) as error:
                problems.append(f"{folder}: {error}")
                continue
            problems += test_contracts(folder, environment=env)
        return problems
    with tempfile.TemporaryDirectory() as scratch:
        directory = Path(scratch)
        for folder in officials + [folder for folder in folders if folder.resolve() not in names]:
            (directory / (folder.name + ".tgskin")).write_bytes(pack(folder))
        for folder in folders:
            command = [str(loom), "skin-check", str(directory / (folder.name + ".tgskin")), "--build", app_build()]
            if folder.resolve() not in names:
                command.append("--user")
            result = subprocess.run(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if result.returncode:
                lines = [line for line in result.stdout.splitlines() if line.strip()] or [f"loom skin-check exited with {result.returncode}"]
                problems += [f"{folder}: {line}" for line in lines]
            else:
                problems += test_contracts(folder, environment=env)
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
        for group in sources(folder).values():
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
