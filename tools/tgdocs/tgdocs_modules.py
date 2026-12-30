import json
import os
import re
import sys

sys.path.append(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))

from lint_deps_manifest import Call, ManifestError, SList, evaluate

SKIP_DIRS = {".build", ".swiftpm", "node_modules", "Fixtures", "fixtures", ".git", "__pycache__", "DerivedData"}
HUBS = ("TelegramTheme", "TelegramContext", "Localization", "TelegramUtils", "InAppSettings", "InputDataUI")
LIBRARIES_PATH = "packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json"
DICTATOR_PACKAGES = "tools/agent-harness/Packages"
CARD_BUDGET = 9000

TUPLE_DEP = re.compile(r'\(\s*"([A-Za-z0-9_]+)"\s*,\s*"(\.\.?/[^"]+)"\s*\)')
PACKAGE_DEP = re.compile(r'\.package\(\s*(?:name:\s*"([^"]+)"\s*,\s*)?(?:path|url):\s*"([^"]+)"')
TARGET_KINDS = ("target", "executableTarget", "testTarget", "binaryTarget", "systemLibrary", "macro")
TARGET_DEF = re.compile(r'\.(target|executableTarget|testTarget|binaryTarget|systemLibrary|macro)\(\s*name:\s*"([^"]+)"(?!\s*,\s*condition:)')
PACKAGE_NAME = re.compile(r'Package\(\s*name:\s*"([^"]+)"')
PRODUCT_DEF = re.compile(r'\.(library|executable)\(\s*name:\s*"([^"]+)"')
PRODUCT_REF = re.compile(r'\.product\(\s*name:\s*"([^"]+)"\s*,\s*package:\s*"([^"]+)"')
TYPE_DECL = re.compile(r"^([ \t]*)((?:@[A-Za-z_]+(?:\([^)\n]*\))?[ \t]+)*)((?:(?:public|open|internal|fileprivate|private|final|indirect|nonisolated)[ \t]+)*)(class|struct|enum|protocol|actor)[ \t]+([A-Z][A-Za-z0-9_]*)", re.M)
PUBLIC_FUNC = re.compile(r"^(?:@[A-Za-z_]+(?:\([^)\n]*\))?[ \t]+)*(?:public|open)[ \t]+func[ \t]+([A-Za-z_][A-Za-z0-9_]*)", re.M)
APP_ACTION = re.compile(r'static var (\w+): (?:Self|AppAction<[^\n{}]+>) \{ (?:Self)?\.init\("([^"]+)"\) \}')
MAKE_BUNDLED = re.compile(r'\.bundled\(id:\s*"([^"]+)"')
IMPLEMENT = re.compile(r'\.implement(?:Source|Action|Async|Stream|Value)?\(\s*"([A-Za-z0-9_]+)\.([A-Za-z0-9_.]+)"')
LIB_REF = re.compile(r"LoomTelegramLibraries\.([a-zA-Z0-9_]+)")
LIB_LOOKUP = re.compile(r'LoomTelegramLibraries\.library\("([a-zA-Z0-9_]+)"\)')
TEST_CLASS = re.compile(r"class[ \t]+(\w+)[ \t]*:[ \t]*XCTestCase")
LOOM_IMPORT = re.compile(r"^import[ \t]+([A-Za-z0-9_.]+)", re.M)
CATALOG_TOKEN = re.compile(r'("(?:[^"\\]|\\.)*")(\s*:)?|[][{}]')
INSTALL_HOOK = re.compile(r"\b([A-Z]\w*Hooks)\.(?:install\w*\(|shared\s*=|current\s*=|set\()")
REGISTER_ACTION = re.compile(r"(?:AppActions\.register|registerAccountAction)\(\s*\.(\w+)")
REGISTER_SCREENS = re.compile(r"\b([A-Z]\w*LoomScreens)\.register\(\)")


def walk_files(top, exts, skip_tests=False):
    for directory, dirs, files in os.walk(top):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS and not d.startswith(".") and not (skip_tests and d == "Tests"))
        for name in sorted(files):
            if name.endswith(exts):
                full = os.path.join(directory, name)
                yield full


def read(path):
    try:
        with open(path, "rb") as handle:
            return handle.read().decode("utf-8", "replace")
    except OSError:
        return None


def first_paragraph(markdown):
    lines = markdown.split("\n")
    paragraph = []
    fence = False
    for line in lines:
        stripped = line.strip()
        if stripped.startswith("```"):
            fence = not fence
            if paragraph:
                break
            continue
        if fence:
            continue
        if stripped.startswith("#") or stripped.startswith("|") or stripped.startswith("!["):
            if paragraph:
                break
            continue
        if not stripped:
            if paragraph:
                break
            continue
        paragraph.append(stripped)
    text = " ".join(paragraph)
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)
    return text[:400]


def agents_table(root):
    text = read(os.path.join(root, "AGENTS.md")) or ""
    table = {}
    in_modules = False
    for line in text.split("\n"):
        if line.startswith("### Main modules"):
            in_modules = True
            continue
        if in_modules and line.startswith("#"):
            break
        if in_modules and line.startswith("| `"):
            cells = [c.strip() for c in line.strip("|").split("|")]
            if len(cells) >= 2:
                names = re.findall(r"`([A-Za-z0-9_]+)`", cells[0])
                for name in names:
                    table[name] = (cells[1].replace("`", ""), len(names) > 1 or "..." in cells[0])
    return table


def repo_path(root, path):
    return os.path.relpath(path, root).replace(os.sep, "/")


def values(call, label):
    listed = call.arg(label)
    return listed.values() if isinstance(listed, SList) else []


def evaluated_targets(text):
    try:
        package = evaluate(text).get("package")
    except ManifestError:
        return []
    targets = []
    for target in values(package, "targets") if isinstance(package, Call) else []:
        if not isinstance(target, Call) or target.name not in TARGET_KINDS or not isinstance(target.arg("name"), str):
            continue
        names = [entry.arg("name") if isinstance(entry, Call) else entry for entry in values(target, "dependencies")]
        plugins = [entry.arg("name") for entry in values(target, "plugins") if isinstance(entry, Call)]
        path = target.arg("path")
        targets.append({"name": target.arg("name"), "type": target.name, "path": path if isinstance(path, str) else None,
                        "deps": list(dict.fromkeys(name for name in names if isinstance(name, str))),
                        "plugin": "LoomScreensPlugin" in plugins})
    return targets


def parse_manifest(root, manifest_path, text=None):
    if text is None:
        text = read(manifest_path) or ""
    package_dir = os.path.dirname(manifest_path)
    name_match = PACKAGE_NAME.search(text)
    deps = []
    external = []
    core = "core-xprojects" in text
    labs = []
    seen = set()
    for match in list(TUPLE_DEP.finditer(text)) + list(PACKAGE_DEP.finditer(text)):
        path = match.group(2)
        if path.startswith(("http", "git@")):
            label = match.group(1) or path.rstrip("/").split("/")[-1].replace(".git", "")
            if label not in seen:
                seen.add(label)
                external.append(label)
            continue
        resolved = os.path.relpath(os.path.normpath(os.path.join(package_dir, path)), root)
        parts = resolved.split(os.sep)
        if parts[0] == "packages" and len(parts) == 2:
            dep = parts[1]
        elif parts[:3] == DICTATOR_PACKAGES.split("/") and len(parts) == 4:
            dep = parts[3]
        elif parts[0] == "tools":
            dep = "/".join(parts[:2])
            labs.append(dep)
            continue
        else:
            dep = None
            label = match.group(1) or parts[-1]
            if "telegram-ios" in resolved or parts[0] == "submodules" or parts[0] == "third-party":
                if "telegram-ios" in resolved:
                    core = True
                if label not in seen:
                    seen.add(label)
                    external.append(label + " (" + resolved + ")")
            continue
        if dep not in seen:
            seen.add(dep)
            deps.append(dep)
    targets = evaluated_targets(text)
    known = {target["name"] for target in targets}
    targets += [target for target in matched_targets(text) if target["name"] not in known]
    for target in targets:
        path = target["path"] or ("Tests/" if target["type"] == "testTarget" else "Sources/") + target["name"]
        target["path"] = repo_path(root, os.path.join(package_dir, path))
    products = [m.group(2) for m in PRODUCT_DEF.finditer(text)]
    return {"package": name_match.group(1) if name_match else os.path.basename(package_dir), "deps": deps, "external": external,
            "core": core, "targets": targets, "products": products, "labs": labs}


def matched_targets(text):
    targets = []
    matches = list(TARGET_DEF.finditer(text))
    for number, match in enumerate(matches):
        end = matches[number + 1].start() if number + 1 < len(matches) else len(text)
        chunk = text[match.start():end]
        kind, target = match.group(1), match.group(2)
        path_match = re.search(r'\bpath:\s*"([^"]+)"', chunk)
        target_deps = [m.group(1) for m in PRODUCT_REF.finditer(chunk)]
        dep_block = re.search(r"dependencies:\s*\[(.*?)\]", chunk, re.S)
        if dep_block:
            for bare in re.findall(r'(?<![:\w])"([A-Za-z0-9_]+)"', dep_block.group(1)):
                if bare not in target_deps:
                    target_deps.append(bare)
        if "deps.map" in chunk:
            for tuple_match in TUPLE_DEP.finditer(text):
                if tuple_match.group(1) not in target_deps:
                    target_deps.append(tuple_match.group(1))
        targets.append({"name": target, "type": kind, "path": path_match.group(1) if path_match else None,
                        "deps": target_deps, "plugin": "LoomScreensPlugin" in chunk})
    return targets


def scan_sources(root, top):
    types = []
    funcs = []
    hooks = []
    actions = []
    made = []
    implemented = {}
    library_refs = set()
    library_files = []
    tests = {}
    doc_comments = {}
    count = 0
    stamp = 0
    loom = {}
    for full in walk_files(top, (".swift", ".loom")):
        count += 1
        try:
            stamp = max(stamp, os.stat(full).st_mtime_ns)
        except OSError:
            continue
        path = repo_path(root, full)
        text = read(full)
        if text is None:
            continue
        if full.endswith(".loom"):
            base = os.path.basename(full)[:-5]
            if base.endswith((".test", ".mock")):
                continue
            imports = LOOM_IMPORT.findall(text)
            analytics = re.search(r'^meta analytics\s*=\s*"([^"]+)"', text, re.M)
            presentation = re.search(r'^meta presentation\s*=\s*"([^"]+)"', text, re.M)
            loom[base] = {"path": path, "imports": imports, "analytics": analytics.group(1) if analytics else "",
                          "presentation": presentation.group(1) if presentation else ""}
            continue
        in_tests = "/Tests/" in "/" + path
        if in_tests:
            classes = TEST_CLASS.findall(text)
            if classes or (re.search(r"^\s*import\s+Testing\b", text, re.M) and re.search(r"^\s*@Test\b", text, re.M)):
                parts = path.split("/")
                target = parts[parts.index("Tests") + 1] if "Tests" in parts and parts.index("Tests") + 1 < len(parts) - 1 else "Tests"
                tests.setdefault(target, []).extend(classes)
            continue
        line_of = LineCounter(text)
        if "class" in text or "struct" in text or "enum" in text or "protocol" in text:
            for match in TYPE_DECL.finditer(text):
                indent, attributes, modifiers, kind, name = match.groups()
                if indent:
                    continue
                access = "open" if "open" in modifiers else "public" if "public" in modifiers else "private" if "private" in modifiers else "internal"
                line = line_of(match.start())
                types.append([name, kind, access, path, line])
                if name.endswith("Hooks"):
                    hooks.append([name, path, line])
                start = text.rfind("\n", 0, match.start())
                before = text[max(0, start - 600):start].split("\n")
                comment = []
                for previous in reversed(before):
                    stripped = previous.strip()
                    if stripped.startswith("///"):
                        comment.insert(0, stripped[3:].strip())
                    elif stripped.startswith("@") or not stripped and not comment:
                        continue
                    else:
                        break
                if comment:
                    doc_comments[name] = " ".join(comment)[:300]
        if "public func" in text or "open func" in text:
            for match in PUBLIC_FUNC.finditer(text):
                funcs.append([match.group(1), path, line_of(match.start())])
        if ".init(\"" in text:
            for match in APP_ACTION.finditer(text):
                actions.append([match.group(1), match.group(2), path, line_of(match.start())])
        if ".bundled(id:" in text:
            for match in MAKE_BUNDLED.finditer(text):
                made.append([match.group(1), path, line_of(match.start())])
        if ".implement" in text:
            for match in IMPLEMENT.finditer(text):
                implemented.setdefault(match.group(1), set()).add(path)
            if os.path.basename(path).endswith("LoomLibrary.swift"):
                library_files.append(path)
        if "LoomTelegramLibraries." in text:
            library_refs.update(symbol for symbol in LIB_REF.findall(text) if symbol != "library")
            library_refs.update(LIB_LOOKUP.findall(text))
    return {"types": types, "funcs": funcs, "hooks": hooks, "actions": actions, "made": made,
            "implemented": {k: sorted(v) for k, v in implemented.items()}, "library_refs": sorted(library_refs),
            "library_files": sorted(set(library_files)), "tests": tests, "doc_comments": doc_comments,
            "count": count, "stamp": stamp, "loom": loom}


class LineCounter:
    def __init__(self, text):
        self.text = text
        self.position = 0
        self.line = 1

    def __call__(self, position):
        if position < self.position:
            self.position = 0
            self.line = 1
        self.line += self.text.count("\n", self.position, position)
        self.position = position
        return self.line


def catalog_name_lines(text):
    line_of = LineCounter(text)
    library = ["[", "{"]
    function = library + ["functions", "{"]
    scope = []
    key = None
    lines = []
    for token in CATALOG_TOKEN.finditer(text):
        value = token[0]
        if value in ("[", "{"):
            scope.append("functions" if value == "[" and key == "functions" and scope == library else value)
            if scope == library:
                lines.append([None, []])
            elif scope == function:
                lines[-1][1].append(None)
        elif value in ("]", "}"):
            scope.pop()
        elif token[2] and (scope == library or scope == function):
            key = json.loads(token[1])
            if key == "name":
                if scope == library:
                    lines[-1][0] = line_of(token.start())
                else:
                    lines[-1][1][-1] = line_of(token.start())
            continue
        key = None
    return lines


class CatalogError(Exception):
    pass


def library_declarations(root):
    text = read(os.path.join(root, LIBRARIES_PATH)) or "[]"
    try:
        return checked_declarations(text)
    except (AttributeError, KeyError, TypeError, ValueError) as error:
        reason = "not valid JSON" if isinstance(error, ValueError) else "expected a list of libraries, each with a name, a summary and functions"
        raise CatalogError("%s: %s" % (LIBRARIES_PATH, reason)) from error


def checked_declarations(text):
    catalog = json.loads(text)
    if not isinstance(catalog, list) or not all(isinstance(entry, dict) for entry in catalog):
        raise TypeError
    libraries = {}
    for entry, (line, function_lines) in zip(catalog, catalog_name_lines(text)):
        name = entry["name"]
        functions = [[function["name"], ",".join(function.get("parameters", [])),
                      function["kind"], function["access"], function["summary"], function_line,
                      function.get("appData", ""), function.get("host", "")]
                     for function, function_line in zip(entry["functions"], function_lines)]
        if not all(isinstance(value, str) for value in [name, entry["summary"]] + [function[index] for function in functions for index in (0, 2, 3, 4)]):
            raise TypeError
        libraries[name] = {"symbol": entry.get("symbol", name), "line": line, "summary": entry["summary"], "functions": functions}
        if entry.get("binding"):
            libraries[name]["binding"] = entry["binding"]
    return libraries


def bound_classes(data, libraries, root=None, fresh_key=None):
    wanted = {}
    for name, library in libraries.items():
        target, _, cls = library.get("binding", "").partition(".")
        if cls:
            wanted.setdefault(target, {}).setdefault(cls, []).append(name)
    matches = {}
    for key, module in data["modules"].items():
        targets = [t for t in module.get("targets", []) if t["name"] in wanted]
        if targets and root is not None and key != fresh_key:
            module = refresh_if_stale(root, data, key)
            targets = [t for t in module.get("targets", []) if t["name"] in wanted]
        for target in targets:
            prefix = target["path"].rstrip("/") + "/"
            for cls, kind, access, path, _ in module.get("types", []):
                if kind == "class" and access != "private" and path.startswith(prefix):
                    for name in wanted[target["name"]].get(cls, []):
                        matches.setdefault(name, set()).add((key, path))
    return {name: next(iter(paths)) for name, paths in matches.items() if len(paths) == 1}


def scan_package(root, package_dir, kind="package"):
    manifest = os.path.join(package_dir, "Package.swift")
    info = parse_manifest(root, manifest) if os.path.isfile(manifest) else {"package": os.path.basename(package_dir), "deps": [], "external": [], "core": False, "targets": [], "products": [], "labs": []}
    sources = scan_sources(root, package_dir)
    readme = os.path.join(package_dir, "README.md")
    module = {
        "name": os.path.basename(package_dir),
        "kind": kind,
        "path": repo_path(root, package_dir),
        "package_name": info["package"],
        "deps": info["deps"],
        "external": info["external"],
        "core": info["core"],
        "targets": info["targets"],
        "products": info["products"],
        "lab_deps": info["labs"],
        "readme": repo_path(root, readme) if os.path.isfile(readme) else "",
        "readme_purpose": first_paragraph(read(readme) or "") if os.path.isfile(readme) else "",
        "run_tests": repo_path(root, os.path.join(package_dir, "Tests/run-tests.sh")) if os.path.isfile(os.path.join(package_dir, "Tests/run-tests.sh")) else "",
    }
    module.update(sources)
    return module


def scan_all(root):
    modules = {}
    watch_files = []
    watch_dirs = ["packages", "Telegram-Mac", "tools"]
    packages = os.path.join(root, "packages")
    dictator_packages = os.path.join(root, DICTATOR_PACKAGES)
    package_dirs = [os.path.join(packages, name) for name in sorted(os.listdir(packages))]
    if os.path.isdir(dictator_packages):
        package_dirs += [os.path.join(dictator_packages, name) for name in sorted(os.listdir(dictator_packages))]
    for package_dir in package_dirs:
        name = os.path.basename(package_dir)
        if not os.path.isfile(os.path.join(package_dir, "Package.swift")):
            continue
        modules[name] = scan_package(root, package_dir)
        watch_files.append(os.path.relpath(os.path.join(package_dir, "Package.swift"), root))
        watch_files.append(os.path.relpath(os.path.join(package_dir, "README.md"), root))
        for target in modules[name]["targets"]:
            if os.path.isdir(os.path.join(root, target["path"])):
                watch_dirs.append(target["path"])
                loom_dir = os.path.join(root, target["path"], "Loom")
                if os.path.isdir(loom_dir):
                    watch_dirs.append(os.path.relpath(loom_dir, root))
    tools = os.path.join(root, "tools")
    for manifest in sorted(_lab_manifests(tools)):
        lab_dir = os.path.dirname(manifest)
        lab_name = repo_path(root, lab_dir)
        module = scan_package(root, lab_dir, kind="lab")
        module["name"] = lab_name
        modules[lab_name] = module
        watch_files.append(os.path.relpath(manifest, root))
    harness = os.path.join(root, "tools/agent-harness")
    if os.path.isfile(os.path.join(harness, "Package.swift")):
        module = scan_package(root, harness, kind="harness")
        module["name"] = "Dictator"
        modules["Dictator"] = module
        watch_files.append("tools/agent-harness/Package.swift")
    app_dir = os.path.join(root, "Telegram-Mac")
    for name in sorted(os.listdir(app_dir)):
        service_dir = os.path.join(app_dir, name)
        if name.endswith(("Service", "Helper", "Verifier")) and os.path.isdir(service_dir):
            module = scan_package(root, service_dir, kind="service")
            client = name[:-7] + "XPC" if name.endswith("Service") else ""
            module["client"] = client if client in modules else ""
            modules[name] = module
    app = scan_app(root)
    modules["Telegram-Mac"] = app
    watch_files.append(LIBRARIES_PATH)
    watch_files.append("AGENTS.md")
    for tool_file in ("tgdocs_core.py", "tgdocs_modules.py", "../lint_deps_manifest.py"):
        watch_files.append(os.path.join(os.path.dirname(os.path.abspath(__file__)), tool_file))
    hooks_dir = os.path.join(root, "Telegram-Mac/packages-integration/hooks")
    for name in sorted(os.listdir(hooks_dir)):
        watch_files.append(os.path.relpath(os.path.join(hooks_dir, name), root))
    linked = set(re.findall(r"productName = ([A-Za-z0-9_]+);", read(os.path.join(root, "Telegram.xcodeproj/project.pbxproj")) or ""))
    watch_files.append("Telegram.xcodeproj/project.pbxproj")
    flow_tests = scan_flow_tests(root, modules)
    return {"modules": modules, "installers": app["installers"], "action_registrations": app["action_registrations"],
            "screen_enums": app["screen_enums"], "flow_tests": flow_tests, "linked": sorted(linked),
            "agents_table": agents_table(root), "libraries": library_declarations(root),
            "watch_files": watch_files, "watch_dirs": sorted(set(watch_dirs))}


def _lab_manifests(tools):
    for directory, dirs, files in os.walk(tools):
        depth = os.path.relpath(directory, tools).count(os.sep)
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS and not d.startswith(".") and d not in ("agent-harness", "Sources", "Compatibility", "pkg") and depth < 2)
        if "Package.swift" in files and directory != tools:
            yield os.path.join(directory, "Package.swift")


def scan_app(root):
    app_dir = os.path.join(root, "Telegram-Mac")
    installers = {}
    action_registrations = {}
    screen_enums = {}
    wiring = os.path.join(root, "packages/AppWiring/Sources")
    for top in [os.path.join(app_dir, name) for name in ("packages-integration", "app", "account")] + [wiring]:
        for full in walk_files(top, (".swift",)):
            text = read(full) or ""
            path = repo_path(root, full)
            counter = LineCounter(text)
            for match in INSTALL_HOOK.finditer(text):
                installers.setdefault(match.group(1), [path, counter(match.start())])
            for match in REGISTER_ACTION.finditer(text):
                action_registrations.setdefault(match.group(1), [path, counter(match.start())])
            for match in REGISTER_SCREENS.finditer(text):
                screen_enums.setdefault(match.group(1), [path, counter(match.start())])
    module = scan_package(root, os.path.join(app_dir, "app"), kind="app")
    module.update({"name": "Telegram-Mac", "path": "Telegram-Mac", "installers": installers, "action_registrations": action_registrations,
                   "screen_enums": screen_enums,
                   "readme_purpose": "The thin app target: launch (app/), the concrete AccountContext (account/), hook installers and bridges (packages-integration/hooks/), the XPC helper services (<Name>Service/) and the strings (en.lproj/Localizable.strings)."})
    return module


def scan_flow_tests(root, modules):
    screen_ids = set()
    for module in modules.values():
        screen_ids.update(module.get("loom", {}).keys())
    flow = {}
    tests_root = os.path.join(root, "packages/LoomTelegram/Tests")
    quoted = re.compile(r'"([a-z][A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]+)+)"|/Loom/([A-Za-z0-9_.-]+)\.loom')
    for full in walk_files(tests_root, (".swift",)):
        text = read(full) or ""
        path = repo_path(root, full)
        found = set()
        for match in quoted.finditer(text):
            screen = match.group(1) or match.group(2)
            if screen in screen_ids:
                found.add(screen)
        for screen in found:
            flow.setdefault(screen, []).append(path)
    return flow


def module_purpose(data, module):
    name = module["name"]
    if module.get("readme_purpose"):
        return module["readme_purpose"], "README"
    table = data.get("agents_table", {})
    if name in table and not table[name][1]:
        return table[name][0], "AGENTS.md"
    group = table[name][0] if name in table else ""
    comments = module.get("doc_comments", {})
    stem = name[:-2] if name.endswith("UI") else name
    for type_name in (name, stem):
        if type_name in comments:
            return comments[type_name], "doc comment"
    pieces = []
    if module["kind"] == "service":
        client = module.get("client")
        pieces.append("Sandboxed XPC helper service%s." % ((" (client package %s)" % client) if client else ""))
    if name.endswith("XPC") and module["kind"] == "package":
        service = name[:-3] + "Service"
        if service in data["modules"]:
            pieces.append("Client of the %s XPC helper (Telegram-Mac/%s)." % (service, service))
    libraries = data.get("libraries", {})
    implemented = [lib for lib in sorted(module.get("implemented", {})) if lib in libraries]
    if implemented:
        described = []
        for lib in implemented[:4]:
            summary = libraries[lib]["summary"]
            described.append("%s: %s" % (lib, summary if len(summary) < 160 else summary[:157] + "…"))
        pieces.append("Implements the Loom libraries " + "; ".join(described))
    screens = sorted(module.get("loom", {}))
    if screens:
        pieces.append("Loom documents: " + ", ".join(screens[:8]) + (" (+%d more)" % (len(screens) - 8) if len(screens) > 8 else "") + ".")
    if not pieces:
        public = [t[0] for t in module.get("types", []) if t[2] in ("public", "open")][:6]
        if public:
            pieces.append("Main types: " + ", ".join(public) + ".")
    generated = " ".join(pieces) or "Swift package."
    if group:
        return "%s (AGENTS.md group: %s)" % (generated, group), "generated"
    return generated, "generated"


def dependents_map(data):
    reverse = {}
    for name, module in data["modules"].items():
        for dep in module.get("deps", []):
            reverse.setdefault(dep, []).append(name)
    return reverse


def module_kind(data, module):
    name = module["name"]
    if module["kind"] != "package":
        return module["kind"]
    if name == "Loom":
        return "engine"
    if name in HUBS:
        return "hub"
    if name.endswith("XPC"):
        return "xpc"
    if module.get("loom"):
        return "screens"
    return "library"


def module_rows(data):
    reverse = dependents_map(data)
    rows = []
    for name in sorted(data["modules"], key=str.lower):
        module = data["modules"][name]
        purpose, _ = module_purpose(data, module)
        rows.append({"name": name, "kind": module_kind(data, module), "path": module["path"],
                     "dependents": len(reverse.get(name, [])), "purpose": purpose})
    return rows


def resolve_module(data, name):
    modules = data["modules"]
    if name in modules:
        return (name, None)
    lowered = name.lower().strip("/")
    aliases = {"telegram": "Telegram-Mac", "app": "Telegram-Mac", "agent-harness": "Dictator", "harness": "Dictator", "tools/agent-harness": "Dictator"}
    if lowered in aliases:
        return (aliases[lowered], None)
    for key in modules:
        if key.lower() == lowered or key.lower().endswith("/" + lowered) or modules[key]["path"].lower() == lowered:
            return (key, None)
    for key, module in modules.items():
        for target in module.get("targets", []):
            if target["name"].lower() == lowered:
                return (key, target["name"])
    for key, module in modules.items():
        if module.get("package_name", "").lower() == lowered:
            return (key, None)
    return None


def suggest_modules(data, name):
    import difflib
    names = list(data["modules"])
    for module in data["modules"].values():
        names.extend(t["name"] for t in module.get("targets", []))
    return difflib.get_close_matches(name, names, n=5, cutoff=0.5)


def refresh_if_stale(root, data, key):
    module = data["modules"][key]
    if module["kind"] not in ("package", "lab", "harness", "service"):
        return module
    top = os.path.join(root, module["path"])
    count = 0
    stamp = 0
    for full in walk_files(top, (".swift", ".loom")):
        count += 1
        try:
            stamp = max(stamp, os.stat(full).st_mtime_ns)
        except OSError:
            pass
    if count == module["count"] and stamp == module["stamp"]:
        return module
    fresh = scan_package(root, top, kind=module["kind"])
    fresh["name"] = module["name"]
    if "client" in module:
        fresh["client"] = module["client"]
    data["modules"][key] = fresh
    return fresh


def test_command(data, module, target, class_name):
    name = module["name"]
    if module.get("run_tests"):
        return "%s -only-testing:%s -derivedDataPath <scratchpad>/dd-%s   (xcodebuild; needs the core artefacts: tools/wt-warm.sh --link)" % (
            module["run_tests"], target + "/" + class_name if class_name else target, name.lower())
    class_name = class_name or target
    if name in ("Loom", "LoomTelegram"):
        return '../loom-ui-refactoring/tools/testcache.sh "$PWD" -- --filter %s' % class_name
    command = "swift test --package-path %s --filter %s" % (module["path"], class_name)
    if module.get("core") or depends_on_core(data, name):
        command += "   (needs submodules/telegram-ios: tools/wt-warm.sh --link or agent-scratch/link-pins.sh)"
    return command


def depends_on_core(data, name, seen=None):
    if seen is None:
        seen = set()
    if name in seen:
        return False
    seen.add(name)
    module = data["modules"].get(name)
    if module is None:
        return False
    if module.get("core"):
        return True
    return any(depends_on_core(data, dep, seen) for dep in module.get("deps", []))


def rank_types(module):
    name = module["name"]
    stem = name[:-2] if name.endswith("UI") else name

    def weight(entry):
        type_name, kind, access = entry[0], entry[1], entry[2]
        score = 0
        if access in ("public", "open"):
            score += 4
        if type_name.startswith(stem) or stem in type_name:
            score += 2
        if type_name.endswith(("Hooks", "LoomLibrary", "LoomScreens", "Controller", "Host", "Model", "Context", "Engine", "Service", "Store", "Manager")):
            score += 2
        if kind == "protocol":
            score += 1
        if type_name.startswith(("Strings", "L")) and len(type_name) < 3:
            score -= 10
        return (-score, type_name)

    seen = set()
    ranked = []
    for entry in sorted(module.get("types", []), key=weight):
        if entry[0] in seen or entry[0] == "L":
            continue
        seen.add(entry[0])
        ranked.append(entry)
    return ranked


def module_card(root, data, resolved, live=True):
    key, target_name = resolved
    module = refresh_if_stale(root, data, key) if live else data["modules"][key]
    reverse = dependents_map(data)
    purpose, source = module_purpose(data, module)
    libraries = data.get("libraries", {})
    card = {
        "name": module["name"],
        "kind": module_kind(data, module),
        "path": module["path"],
        "purpose": purpose,
        "purpose_source": source,
        "readme": module.get("readme", ""),
        "target": target_name,
        "targets": [{"name": t["name"], "type": t["type"], "path": t["path"]} for t in module.get("targets", [])],
        "dependencies": module.get("deps", []),
        "external_dependencies": module.get("external", []),
        "dependents": sorted(reverse.get(module["name"], [])),
        "linked_by_app": module.get("package_name") in data.get("linked", []) or any(p in data.get("linked", []) for p in module.get("products", [])),
        "source_files": module.get("count", 0),
    }
    if target_name:
        for target in module.get("targets", []):
            if target["name"] == target_name:
                card["target_dependencies"] = target["deps"]
                card["target_path"] = target["path"]
    ranked = rank_types(module)
    if card.get("target_path"):
        prefix = card["target_path"].rstrip("/") + "/"
        ranked = [t for t in ranked if t[3].startswith(prefix)]
    card["entry_points"] = [{"name": t[0], "kind": t[1], "access": t[2], "at": "%s:%d" % (t[3], t[4])} for t in ranked[:18]]
    card["type_count"] = len(module.get("types", []))
    card["public_functions"] = ["%s  %s:%d" % (f[0], f[1], f[2]) for f in module.get("funcs", [])[:10]]
    screens = []
    for screen_id in sorted(module.get("loom", {})):
        info = module["loom"][screen_id]
        screens.append({"id": screen_id, "path": info["path"], "imports": info["imports"],
                        "flow_tests": data.get("flow_tests", {}).get(screen_id, [])})
    card["screens"] = screens
    target_names = {target_name} if target_name else {t["name"] for t in module.get("targets", [])}
    declared = {name: lib for name, lib in libraries.items() if lib.get("binding", "").partition(".")[0] in target_names}
    bindings = bound_classes(data, declared, root if live else None, fresh_key=key)
    card["bound_libraries"] = [{"name": name, "binding": declared[name]["binding"], "path": path}
                               for name, (owner, path) in sorted(bindings.items()) if owner == key]
    implemented = module.get("implemented", {})
    card["libraries"] = [{"name": lib, "summary": libraries.get(lib, {}).get("summary", ""), "implemented_in": implemented[lib],
                          "declared_at": "%s:%d" % (LIBRARIES_PATH, libraries[lib]["line"]) if lib in libraries else ""}
                         for lib in sorted(implemented)]
    installers = data.get("installers", {})
    card["hooks"] = [{"name": h[0], "at": "%s:%d" % (h[1], h[2]),
                      "installed_at": "%s:%d" % tuple(installers[h[0]]) if h[0] in installers else ""} for h in module.get("hooks", [])]
    registrations = data.get("action_registrations", {})
    card["app_actions"] = [{"name": a[0], "key": a[1], "at": "%s:%d" % (a[2], a[3]),
                            "registered_at": "%s:%d" % tuple(registrations[a[0]]) if a[0] in registrations else ""} for a in module.get("actions", [])[:25]]
    card["app_action_count"] = len(module.get("actions", []))
    screen_enums = data.get("screen_enums", {})
    card["screen_registration"] = ["%s() installed at %s:%d" % (enum, screen_enums[enum][0], screen_enums[enum][1])
                                   for enum in sorted(screen_enums) if any(t[0] == enum for t in module.get("types", []))]
    tests = []
    for target, classes in sorted(module.get("tests", {}).items()):
        unique = sorted(set(classes))
        tests.append({"target": target, "classes": unique[:12], "class_count": len(unique),
                      "run": test_command(data, module, target, unique[0] if unique else None)})
    flow = sorted({path for screen in screens for path in screen["flow_tests"]})
    card["tests"] = tests
    card["flow_tests"] = flow[:20]
    if flow:
        card["flow_test_run"] = '../loom-ui-refactoring/tools/testcache.sh "$PWD" -- --filter %s' % os.path.basename(flow[0])[:-6]
    labs = sorted(name for name, other in data["modules"].items() if other["kind"] == "lab" and module["name"] in other.get("deps", []))
    card["labs"] = labs
    if module["kind"] == "app":
        card["installers"] = ["%s  %s:%d" % (name, value[0], value[1]) for name, value in sorted(installers.items())]
        card["services"] = sorted(name for name, other in data["modules"].items() if other["kind"] == "service")
    if module["kind"] == "service":
        card["client"] = module.get("client", "")
        card["files"] = sorted(os.listdir(os.path.join(root, module["path"])))[:30]
    if module["kind"] == "lab":
        build = os.path.join(root, module["path"], "build.sh")
        card["build"] = repo_path(root, build) if os.path.isfile(build) else "swift build --package-path %s -c release" % module["path"]
    card["notes"] = card_notes(data, module)
    return card


def card_notes(data, module):
    notes = []
    name = module["name"]
    if name in HUBS:
        notes.append("Hub: keep feature code out; an API change here recompiles most packages (AGENTS.md, Dependencies).")
    if name == "HostedRows":
        notes.append("Legacy UI: no polish, refactors or perf work; only deletions, Loom hooks, crash and security fixes.")
    if module.get("loom"):
        notes.append("Screens: edit the .loom, see it live (docs/START_HERE.md §4); per-screen app code goes in a *LoomLibrary.swift.")
    if module.get("hooks"):
        notes.append("App-only code is reached through the hooks above; their installers live in Telegram-Mac/packages-integration/hooks or packages/AppWiring.")
    if name.endswith("XPC") or module["kind"] == "service":
        notes.append("Untrusted bytes are parsed only in the service; the app admits bounded, validated results (docs/START_HERE.md §10).")
    if name == "Loom":
        notes.append("Submodule (TelegramMessenger/Loom): commit inside packages/Loom, push there, then commit the gitlink.")
    if module.get("path", "").startswith(DICTATOR_PACKAGES + "/"):
        notes.append("Lives in Dictator (TelegramMessenger/Dictator) at %s: commit inside tools/agent-harness, push to main, then commit the gitlink; its strings stay in Telegram-Mac/en.lproj/Localizable.strings (tools/l10n gen)." % module["path"])
    if module["kind"] == "harness":
        notes.append("Submodule (TelegramMessenger/Dictator): commit inside tools/agent-harness, push to main, then commit the gitlink.")
    return notes


def render_card(card):
    lines = []
    title = card["name"] + (" › target " + card["target"] if card.get("target") else "")
    lines.append("# %s  (%s, %s)" % (title, card["kind"], card["path"]))
    lines.append(card["purpose"] + ("  [from %s]" % card["purpose_source"] if card["purpose_source"] != "generated" else ""))
    if card.get("readme"):
        lines.append("README: " + card["readme"])
    lines.append("")
    if card.get("target_path"):
        lines.append("Target path: %s" % card["target_path"])
        lines.append("Target dependencies: %s" % (", ".join(card.get("target_dependencies", [])) or "none"))
    if card["targets"]:
        lines.append("Targets: " + ", ".join("%s (%s)" % (t["name"], t["type"].replace("Target", "").replace("target", "lib") or "lib") for t in card["targets"][:24])
                     + (" (+%d)" % (len(card["targets"]) - 24) if len(card["targets"]) > 24 else ""))
    lines.append("Depends on: " + (", ".join(card["dependencies"]) or "nothing in packages/"))
    if card["external_dependencies"]:
        lines.append("External: " + ", ".join(card["external_dependencies"][:12]))
    dependents = card["dependents"]
    lines.append("Used by (%d): %s" % (len(dependents), ", ".join(dependents[:30]) + (" …" if len(dependents) > 30 else "") if dependents else "no package"))
    if card["kind"] not in ("app", "service", "lab", "harness"):
        lines.append("Linked into the app target: %s" % ("yes" if card["linked_by_app"] else "no (only through other packages)"))
    if card["screen_registration"]:
        lines.append("Screen registration: " + "; ".join(card["screen_registration"]))
    if card["hooks"]:
        lines.append("")
        lines.append("Hooks (app-only code):")
        for hook in card["hooks"]:
            lines.append("  %s  %s%s" % (hook["name"], hook["at"], ("  installed " + hook["installed_at"]) if hook["installed_at"] else ""))
    if card["app_actions"]:
        lines.append("App actions (%d, AppActions.register in Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift):" % card["app_action_count"])
        lines.append("  " + ", ".join(a["key"] for a in card["app_actions"][:12]) + (" …" if card["app_action_count"] > 12 else ""))
    if card["entry_points"]:
        lines.append("")
        lines.append("Entry points (%d of %d types; public first):" % (len(card["entry_points"]), card["type_count"]))
    for entry in card["entry_points"]:
        lines.append("  %s %s %s  %s" % (entry["access"], entry["kind"], entry["name"], entry["at"]))
    if card["public_functions"]:
        lines.append("Public functions: " + "; ".join(card["public_functions"][:6]))
    if card["tests"] or card["flow_tests"]:
        lines.append("")
        lines.append("Tests:")
        for test in card["tests"]:
            lines.append("  %s: %s%s" % (test["target"], ", ".join(test["classes"][:8]) or "Swift Testing", " …" if test["class_count"] > 8 else ""))
            lines.append("    run %s: %s" % ("one class" if test["classes"] else "target", test["run"]))
        if card["flow_tests"]:
            lines.append("  Flow tests (LoomTelegramTests): " + ", ".join(os.path.basename(p)[:-6] for p in card["flow_tests"][:10]))
            lines.append("    run: %s" % card["flow_test_run"])
    elif card["kind"] in ("screens", "library", "hub", "xpc"):
        lines.append("")
        lines.append("Tests: none in this package. Add a Tests/<Name>Tests target (swift test), or a flow test in packages/LoomTelegram/Tests for a screen (docs/START_HERE.md §7).")
    if card["labs"]:
        lines.append("Labs linking it: " + ", ".join(card["labs"]))
    if card.get("build"):
        lines.append("Build: " + card["build"])
    if card.get("client") is not None and card["kind"] == "service":
        lines.append("Client package: " + (card["client"] or "(none found)"))
        lines.append("Files: " + ", ".join(card.get("files", [])))
    if card.get("installers"):
        lines.append("")
        lines.append("Hook installers (%d):" % len(card["installers"]))
        for installer in card["installers"][:60]:
            lines.append("  " + installer)
        lines.append("XPC services: " + ", ".join(card.get("services", [])))
    if card["notes"]:
        lines.append("")
        for note in card["notes"]:
            lines.append("Note: " + note)
    if card["screens"]:
        lines.append("")
        lines.append("Loom documents (%d):" % len(card["screens"]))
        for screen in card["screens"][:20]:
            extra = []
            if screen["imports"]:
                extra.append("imports " + ", ".join(screen["imports"][:6]))
            if screen["flow_tests"]:
                extra.append("flow test " + os.path.basename(screen["flow_tests"][0]))
            lines.append("  %s  %s%s" % (screen["id"], screen["path"], ("  (" + "; ".join(extra) + ")") if extra else ""))
        if len(card["screens"]) > 20:
            lines.append("  … %d more (tgdocs module %s --json)" % (len(card["screens"]) - 20, card["name"]))
    if card["bound_libraries"]:
        lines.append("")
        lines.append("Loom libraries bound to classes here:")
        lines.extend("  %s: %s (%s)" % (lib["name"], lib["binding"], lib["path"]) for lib in card["bound_libraries"])
    if card["libraries"]:
        lines.append("")
        lines.append("Loom libraries implemented here:")
        for library in card["libraries"][:8]:
            lines.append("  %s — %s" % (library["name"], library["summary"][:150] or "(no summary)"))
            lines.append("      in %s%s" % (", ".join(library["implemented_in"][:3]), ("; declared " + library["declared_at"]) if library["declared_at"] else ""))
        if len(card["libraries"]) > 8:
            lines.append("  … %d more: %s" % (len(card["libraries"]) - 8, ", ".join(l["name"] for l in card["libraries"][8:40])))
    text = "\n".join(lines)
    if len(text.encode("utf-8")) > CARD_BUDGET:
        text = text.encode("utf-8")[:CARD_BUDGET].decode("utf-8", "ignore").rsplit("\n", 1)[0]
        text += "\n… (clipped at %d bytes; everything: tgdocs module %s --json)" % (CARD_BUDGET, card["name"])
    return text


def module_sections(data):
    sections = []
    for name, module in data["modules"].items():
        purpose, _ = module_purpose(data, module)
        types = [t[0] for t in rank_types(module)[:60]]
        screens = sorted(module.get("loom", {}))
        libs = sorted(module.get("implemented", {}))
        hooks = [h[0] for h in module.get("hooks", [])]
        text_lines = ["Module %s (%s, %s)" % (name, module["kind"], module["path"]), purpose]
        if screens:
            text_lines.append("Loom documents: " + ", ".join(screens[:40]))
        if libs:
            text_lines.append("Loom libraries: " + ", ".join(libs[:30]))
        if hooks:
            text_lines.append("Hooks: " + ", ".join(hooks))
        if module.get("tests"):
            text_lines.append("Tests: " + ", ".join(sorted(module["tests"])))
        text_lines.append("Main types: " + ", ".join(types[:25]))
        text_lines.append("Depends on: " + ", ".join(module.get("deps", [])[:30]))
        text_lines.append("Full card: tgdocs module %s" % name)
        keys = " ".join([name, name, module.get("package_name", "")] + screens[:80] + libs + hooks + types)
        sections.append({"id": "module/" + name, "title": "%s (module)" % name, "path": module["path"], "line": 1,
                         "kind": "module", "prior": 0.85, "text": "\n".join(text_lines), "keys": keys})
    return sections


def library_sections(root, path, data):
    sections = []
    implementations = {}
    for module in data["modules"].values():
        for lib, files in module.get("implemented", {}).items():
            implementations.setdefault(lib, []).extend(files)
    for name, library in sorted(data.get("libraries", {}).items()):
        lines = ["Loom library `%s` (`import %s`) — %s" % (name, name, library["summary"]), "",
                 "Declared: %s:%d (LoomTelegramLibraries.%s)" % (path, library["line"], library["symbol"])]
        if name in implementations:
            lines.append("Implemented in: " + ", ".join(sorted(set(implementations[name]))[:6]))
        lines.append("")
        for function in library["functions"][:60]:
            arguments = function[1]
            lines.append("- `%s.%s(%s)` %s, access %s — %s" % (name, function[0], arguments.replace(",", ", "), function[2], function[3], function[4]))
        if len(library["functions"]) > 60:
            lines.append("- … %d more functions" % (len(library["functions"]) - 60))
        keys = " ".join([name, name] + ["%s.%s %s" % (name, f[0], f[0]) for f in library["functions"]])
        sections.append({"id": "library/" + name, "title": "%s (Loom library)" % name, "path": path, "line": library["line"],
                         "kind": "library", "prior": 0.8, "text": "\n".join(lines), "keys": keys})
    return sections
