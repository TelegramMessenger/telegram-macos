import bisect
import difflib
import json
import os
import re
import sys
import time
from collections import deque
from types import SimpleNamespace

from checkout_links import checkout_links
from lint_common import load_json
from lint_deps_manifest import Call, ManifestError, SList, evaluate
from xcode_project import OpenStepPlistError, loads

HUBS = ("TelegramTheme", "TelegramContext", "Localization", "TelegramUtils", "InAppSettings", "InputDataUI", "SharedCore")
FOUNDATION = ("ApiCredentials", "FoundationUtils", "PlatformMac", "PlatformServices", "Strings", "TelegramRust")
UMBRELLAS = ("SharedCore",)
STANDALONE = ("LoomTelegram",)
SHARED_COMPONENTS = ("InputView", "InlineStickerLayer")
ENGINE = ("Loom", "LoomTelegram")
SHARE_EXTENSION_TARGETS = ("TelegramShare",)
UI_MODULES = ("LoomAppKit", "LoomUI", "InputDataUI", "TelegramTheme", "SharedCore")
NOT_LINTED = ("Loom",)
DICTATOR_PACKAGES = "tools/agent-harness/Packages"
FANOUT_LIMIT = 30
SMALL_PACKAGE_LINES = 3000
SMALL_PACKAGE = "small package"
BASELINE = "tools/lint-deps.baseline.json"
ALLOW = "tools/lint-deps.allow.json"

RULES = {
    "unused": "unused declared dependencies",
    "undeclared": "undeclared imports",
    "screen_to_screen": "screen package depends on a screen package",
    "ui_to_ui": "UI package depends on another UI package",
    "hub_feature": "hub depends on a feature package",
    "foundation_ui": "foundation package depends on UI",
    "xpc_ui": "XPC client package depends on UI",
    "lottie_isolation": "Lottie renderer linked into the app or share extension",
    "share_product": "*Share product used outside the share extension",
    "missing_source": "source in Telegram.xcodeproj that doesn't exist",
    "share_import": "package of the app imported into the share extension",
    "core_member": "SharedCore member declared directly",
    "duplicate": "duplicate declaration (a merge kept both sides)",
    "cycle": "package dependency cycle",
    "new_edge": "new dependency without a reason",
    "small_package": "package under %d lines of Swift and Loom" % SMALL_PACKAGE_LINES,
}
BASELINED = ("unused", "undeclared", "screen_to_screen", "ui_to_ui", "hub_feature", "foundation_ui", "xpc_ui", "share_product", "core_member",
             "duplicate", "cycle", "small_package")

IMPORT_PREFIX = re.compile(r"(?:[^\n;\"/]*;)*[ \t]*((?:@[A-Za-z_]+(?:\([^)\n]*\))?[ \t]+)*)(?:(?:public|internal|private|fileprivate|package|open)[ \t]+)?")
IMPORT_MODULE = re.compile(r"[ \t]+(?:(?:typealias|struct|class|enum|protocol|let|var|func)[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)")
MANIFEST = re.compile(r"Package(?:@swift-[0-9.]+)?\.swift$")
DIRECTIVE = re.compile(r"#(if|elseif|else|endif)\b([^\n]*)")
MODULEMAP = re.compile(r"^\s*(?:explicit\s+|framework\s+)*module\s+([A-Za-z_][A-Za-z0-9_]*)", re.M)
CONDITION_TOKEN = re.compile(r"\s*(&&|\|\||!|\(|\)|[A-Za-z_][A-Za-z0-9_]*\s*\([^)]*\)|[A-Za-z_][A-Za-z0-9_]*)")
SWIFT_MARKER = re.compile(r"//|/\*|\"|#+\"")
COMMENT_MARKER = re.compile(r"/\*|\*/")


SUPPORTED_PLATFORMS = ("macOS", "Linux", "Windows")
SPM_PLATFORM_MAP = {"macOS": "macOS", "linux": "Linux", "windows": "Windows"}
PLATFORM_OS_NAMES = {"macOS": ("macOS", "OSX"), "Linux": ("Linux",), "Windows": ("Windows",)}


class Dependency:
    __slots__ = ("kind", "name", "package_ref", "elem", "package", "modules")

    def __init__(self, kind, name, package_ref, elem):
        self.kind = kind
        self.name = name
        self.package_ref = package_ref
        self.elem = elem
        self.package = None
        self.modules = set()

    @property
    def platforms(self):
        condition = self.elem.value.arg("condition") if isinstance(self.elem.value, Call) else None
        if condition is None:
            return frozenset(SUPPORTED_PLATFORMS)
        if not isinstance(condition, Call):
            return None
        platforms = _elems_values(condition.arg("platforms"))
        if not platforms:
            return frozenset(SUPPORTED_PLATFORMS)
        mapped = set()
        for platform in platforms:
            if not isinstance(platform, Call):
                return None
            mapped.add(SPM_PLATFORM_MAP.get(platform.name, platform.name))
        return frozenset(mapped)

    def is_on(self, platform):
        platforms = self.platforms
        return platforms is None or platform in platforms

    @property
    def is_on_mac(self):
        return self.is_on("macOS")


class Target:
    def __init__(self, package, call):
        self.package = package
        self.name = call.arg("name")
        self.kind = {"testTarget": "test", "executableTarget": "executable", "target": "regular", "plugin": "plugin",
                     "binaryTarget": "binary", "systemLibrary": "system", "macro": "macro"}.get(call.name, call.name)
        self.call = call
        self.dependencies = []
        self.imports = {}
        self.exports = set()
        self.swift = False
        self.directory = None
        self.extra_modules = set()
        self.defines = set()
        self.maybe_defines = set()
        self.partial = False

    @property
    def is_test(self):
        return self.kind == "test"


def report_path(path, root):
    return os.path.relpath(path, root).replace(os.sep, "/")


class Package:
    def __init__(self, root, directory, platform="macOS", portable=False, architecture="arm64"):
        self.root = root
        self.directory = directory
        self.rel = report_path(directory, root)
        self.manifest = os.path.join(directory, "Package.swift")
        with open(self.manifest, encoding="utf-8") as fh:
            self.text = fh.read()
        self.env = evaluate(self.text, platform=platform, portable=portable, architecture=architecture)
        call = self.env.get("package")
        if not isinstance(call, Call) or call.name != "Package":
            raise ManifestError(f"{self.rel}/Package.swift: no `let package = Package(...)`")
        self.call = call
        self.name = call.arg("name") if isinstance(call.arg("name"), str) else os.path.basename(directory)
        self.dir_name = os.path.basename(directory)
        self.refs = {}
        self.ref_elems = []
        for elem in _elems(call.arg("dependencies")):
            dep = elem.value
            if not isinstance(dep, Call) or dep.name != "package":
                continue
            path = dep.arg("path")
            url = dep.arg("url")
            name = dep.arg("name")
            if isinstance(path, str):
                resolved = os.path.normpath(os.path.join(directory, path))
                identity = os.path.basename(resolved)
            elif isinstance(url, str):
                resolved = None
                identity = url.rstrip("/").rsplit("/", 1)[-1].removesuffix(".git")
            else:
                continue
            ref = {"name": name if isinstance(name, str) else identity, "identity": identity, "path": resolved, "elem": elem}
            self.ref_elems.append(ref)
            for key in {ref["name"], identity, identity.lower(), ref["name"].lower()}:
                self.refs.setdefault(key, ref)
        self._require_literal(call, ("products", "dependencies", "targets"), "Package")
        for elem in _elems(call.arg("dependencies")):
            if not isinstance(elem.value, Call):
                raise ManifestError(f"{self.rel}/Package.swift: a package dependency isn't a literal .package(...)")
        self.products = {}
        for elem in _elems(call.arg("products")):
            product = elem.value
            if isinstance(product, Call) and product.name in ("library", "executable", "plugin") and isinstance(product.arg("name"), str):
                self.products[product.arg("name")] = [t for t in _elems_values(product.arg("targets")) if isinstance(t, str)]
        self.targets = {}
        for elem in _elems(call.arg("targets")):
            if not isinstance(elem.value, Call) or not isinstance(elem.value.arg("name"), str):
                raise ManifestError(f"{self.rel}/Package.swift: a target isn't a literal .target(name: ...)")
            target = Target(self, elem.value)
            self._require_literal(elem.value, ("dependencies", "plugins", "sources", "exclude"), target.name)
            for label, kind in (("dependencies", "dependency"), ("plugins", "plugin")):
                for entry in _elems_values(elem.value.arg(label)):
                    if not isinstance(entry, (str, Call)):
                        raise ManifestError(f"{self.rel}/Package.swift: a {kind} of {target.name} isn't a literal entry")
            self.targets[target.name] = target

    def _require_literal(self, call, labels, owner):
        for label in labels:
            value = call.arg(label)
            if value is not None and not isinstance(value, SList):
                raise ManifestError(f"{self.rel}/Package.swift: `{label}` of {owner} isn't a literal array (or + of literal arrays)")

    def ref(self, name):
        if not isinstance(name, str):
            return None
        return self.refs.get(name) or self.refs.get(name.lower())


def _elems(value):
    return value.elems if isinstance(value, SList) else []


def _elems_values(value):
    return [e.value for e in _elems(value)]


class Graph:
    def __init__(self, root, platform="macOS", portable=False, architecture="arm64"):
        self.root = os.path.abspath(root)
        self.platform = platform
        self.architecture = architecture
        self.portable = portable
        self.packages = {}
        self.by_dir = {}
        self.errors = []
        packages_dir = os.path.join(self.root, "packages")
        directories = [(os.path.join(packages_dir, name), f"packages/{name}") for name in sorted(os.listdir(packages_dir))]
        dictator_dir = os.path.join(self.root, DICTATOR_PACKAGES)
        if os.path.isdir(dictator_dir):
            directories += [(os.path.join(dictator_dir, name), f"{DICTATOR_PACKAGES}/{name}") for name in sorted(os.listdir(dictator_dir))]
        elif os.path.isdir(os.path.dirname(dictator_dir)):
            self.errors.append(f"{DICTATOR_PACKAGES} is missing: git submodule update --init -- {os.path.dirname(DICTATOR_PACKAGES)}")
        for directory, rel in directories:
            name = os.path.basename(directory)
            if not os.path.isfile(os.path.join(directory, "Package.swift")):
                if name in NOT_LINTED and os.path.isdir(directory):
                    self.errors.append(f"{rel} is not checked out: git submodule update --init -- {rel}")
                continue
            try:
                package = Package(self.root, directory, platform=platform, portable=portable, architecture=architecture)
            except (ManifestError, OSError, UnicodeDecodeError) as error:
                self.errors.append(f"{rel}/Package.swift: {error}")
                continue
            self.packages[package.dir_name] = package
            self.by_dir[os.path.normpath(directory)] = package
        self.targets = {}
        self.flags = set()
        for package in self.packages.values():
            for target in package.targets.values():
                self.targets.setdefault(target.name, target)
                self._defines(target)
                self.flags |= target.defines
        self.packages_root = os.path.realpath(packages_dir)
        try:
            self.checkout_links = checkout_links(self.root, recognize_materialized=True)
        except ValueError as error:
            self.errors.append(str(error))
            self.checkout_links = {}
        core = self.packages.get("SharedCore")
        self.core_external_paths = {ref["path"] for ref in core.ref_elems if ref["path"]} if core else set()
        for package in self.packages.values():
            for target in package.targets.values():
                self._configure(target)
        for package in self.packages.values():
            for target in package.targets.values():
                self._resolve(target)
        self.external_modules = set()
        for package in self.packages.values():
            for target in package.targets.values():
                for dep in target.dependencies:
                    if dep.package is None and dep.kind != "local":
                        self.external_modules.update(dep.modules)
        self.known_targets = set(self.targets)
        self.known_modules = set(self.targets) | self.external_modules
        for target in self.targets.values():
            self.known_modules |= target.extra_modules
        self._closure_cache = {}
        self._provided_cache = {}

    def linted(self, package):
        return package.dir_name not in NOT_LINTED

    def _defines(self, target):
        for setting in _elems_values(target.call.arg("swiftSettings")):
            if isinstance(setting, Call) and setting.name == "define":
                values = setting.positional()
                if values and isinstance(values[0], str):
                    if any(isinstance(v, Call) and v.name == "when" for v in values[1:]):
                        target.maybe_defines.add(values[0])
                    else:
                        target.defines.add(values[0])

    def _configure(self, target):
        package = target.package
        call = target.call
        path = call.arg("path")
        if isinstance(path, str):
            directory = os.path.normpath(os.path.join(package.directory, path))
        else:
            bases = ("Tests",) if target.is_test else ("Sources", "Source", "src", "srcs")
            directory = os.path.join(package.directory, bases[0], target.name)
            for base in bases:
                candidate = os.path.join(package.directory, base, target.name)
                if os.path.isdir(candidate):
                    directory = candidate
                    break
        target.directory = directory
        if target.kind in ("plugin", "binary", "system", "macro"):
            if target.kind == "system":
                target.extra_modules |= self._modulemap_names(directory)
            return
        sources = [s for s in _elems_values(call.arg("sources")) if isinstance(s, str)]
        excluded = [os.path.normpath(os.path.join(directory, e)) for e in _elems_values(call.arg("exclude")) if isinstance(e, str)]
        roots = [os.path.normpath(os.path.join(directory, s)) for s in sources] if sources else [directory]
        swift_files = []
        for top in roots:
            for path in _walk(top, excluded):
                source = self.checkout_links.get(path, path)
                if source is None or (os.path.islink(path) and not os.path.realpath(path).startswith(self.packages_root + os.sep)):
                    target.partial = True
                elif path.endswith(".swift") and not MANIFEST.match(os.path.basename(path)):
                    swift_files.append((path, source))
                elif path.endswith("module.modulemap"):
                    target.extra_modules |= self._modulemap_names(source)
        target.swift = bool(swift_files)
        flags = self.flags - target.maybe_defines
        for path, source in swift_files:
            text = _read(source)
            if text is not None and "import" in text:
                self._scan_swift(target, path, text, flags)

    def _modulemap_names(self, path):
        if os.path.isdir(path):
            names = set()
            for found in _walk(path, []):
                if found.endswith("module.modulemap"):
                    names |= self._modulemap_names(found)
            return names
        text = _read(path) or ""
        return set(MODULEMAP.findall(text))

    def _scan_swift(self, target, path, text, flags):
        stack = []
        for directive, condition, module, attributes in swift_imports(text):
            if directive:
                condition = condition.split("//", 1)[0].strip()
                if directive == "#if":
                    value = _condition(condition, target.defines, flags, self.platform)
                    stack.append([value, value is True, value is None, "canImport" in condition])
                elif not stack:
                    continue
                elif directive == "#elseif":
                    top = stack[-1]
                    value = _condition(condition, target.defines, flags, self.platform)
                    if top[1] or value is False:
                        top[0] = False
                    else:
                        top[0] = None if top[2] and value is True else value
                    top[1] = top[1] or value is True
                    top[2] = top[2] or value is None
                    top[3] = top[3] or "canImport" in condition
                elif directive == "#else":
                    top = stack[-1]
                    top[0] = False if top[1] else (None if top[2] else True)
                elif directive == "#endif":
                    stack.pop()
                continue
            if any(level[0] is False for level in stack):
                continue
            optional = any(level[3] for level in stack)
            info = target.imports.get(module)
            if info is None or (info["optional"] and not optional):
                target.imports[module] = {"file": report_path(path, self.root), "optional": optional}
            if "@_exported" in attributes:
                target.exports.add(module)

    def _resolve(self, target):
        package = target.package
        for elem in _elems(target.call.arg("dependencies")):
            value = elem.value
            if isinstance(value, str):
                dep = Dependency("byName", value, None, elem)
            elif isinstance(value, Call) and value.name in ("target", "byName", "targetItem") and isinstance(value.arg("name"), str):
                dep = Dependency("local" if value.name != "byName" else "byName", value.arg("name"), None, elem)
            elif isinstance(value, Call) and value.name in ("product", "productItem") and isinstance(value.arg("name"), str):
                dep = Dependency("product", value.arg("name"), value.arg("package"), elem)
            else:
                continue
            if dep.kind == "byName":
                if dep.name in package.targets:
                    dep.kind = "local"
                else:
                    dep.kind = "product"
                    dep.package_ref = dep.name
                    for ref in package.ref_elems:
                        other = self.by_dir.get(ref["path"]) if ref["path"] else None
                        if other and dep.name in other.products:
                            dep.package_ref = ref["name"]
                            break
            if dep.kind == "local":
                dep.package = package
                dep.modules = {dep.name}
            else:
                ref = package.ref(dep.package_ref)
                other = self.by_dir.get(ref["path"]) if ref and ref["path"] else None
                dep.package = other
                if other is not None and dep.name in other.products:
                    dep.modules = set(other.products[dep.name])
                elif other is not None and dep.name in other.targets:
                    dep.modules = {dep.name}
                else:
                    dep.modules = {dep.name}
            target.dependencies.append(dep)

    def provided(self, module):
        cached = self._provided_cache.get(module)
        if cached is not None:
            return cached
        result = {module}
        self._provided_cache[module] = result
        target = self.targets.get(module)
        if target is not None:
            result |= target.extra_modules
            for exported in target.exports:
                result |= self.provided(exported)
        return result

    def dependency_provides(self, dep):
        result = set()
        for module in dep.modules:
            result |= self.provided(module)
            if module in UMBRELLAS:
                result |= self.closure(module)
        return result

    def closure(self, module):
        cached = self._closure_cache.get(module)
        if cached is not None:
            return cached
        result = set()
        self._closure_cache[module] = result
        target = self.targets.get(module)
        if target is not None:
            for dep in target.dependencies:
                for m in dep.modules if dep.is_on(self.platform) else ():
                    result |= self.provided(m)
                    result |= self.closure(m)
        return result

    def target_closure(self, target, skip=None):
        result = set()
        for dep in target.dependencies:
            if dep is skip:
                continue
            for m in dep.modules:
                result |= self.provided(m)
                result |= self.closure(m)
        return result


def _line_comment_end(text: str, start: int) -> int:
    end = text.find("\n", start + 2)
    return len(text) if end < 0 else end + 1


def _block_comment_end(text: str, start: int) -> int:
    depth = 1
    for marker in COMMENT_MARKER.finditer(text, start + 2):
        depth += 1 if marker[0] == "/*" else -1
        if depth == 0:
            return marker.end()
    return len(text)


def _multiline_string_end(text: str, start: int, closing: str) -> int:
    position = text.find(closing, start)
    while position >= 0:
        line = text.rfind("\n", 0, position) + 1
        if not text[line:position].strip():
            return position + len(closing)
        position = text.find(closing, position + 1)
    return len(text)


def _single_line_string_end(text: str, start: int, closing: str, hashes: int) -> int:
    escape = "\\" + "#" * hashes
    position = start
    length = len(text)
    while position < length:
        if text[position] == "\n":
            return position
        if text.startswith(escape, position):
            after = position + len(escape)
            if text.startswith("(", after):
                position = _interpolation_end(text, after + 1)
            else:
                position = after + 1
            continue
        if text.startswith(closing, position):
            return position + len(closing)
        position += 1
    return length


def _interpolation_end(text: str, start: int) -> int:
    depth = 0
    position = start
    length = len(text)
    while position < length:
        char = text[position]
        if char == "\n":
            return position
        if char == '"' or (char == "#" and text[position:].lstrip("#").startswith('"')):
            position, _ = _string_end(text, position)
            continue
        if char == "(":
            depth += 1
        elif char == ")":
            if depth == 0:
                return position + 1
            depth -= 1
        position += 1
    return length


def _string_end(text: str, start: int) -> tuple[int, bool]:
    hashes = 0
    position = start
    while position < len(text) and text[position] == "#":
        hashes += 1
        position += 1
    delimiter = '"""' if text.startswith('"""', position) else '"'
    if delimiter == '"""':
        after = position + 3
        while after < len(text) and text[after] in " \t":
            after += 1
        if after >= len(text) or text[after] != "\n":
            delimiter = '"'
    closing = delimiter + "#" * hashes
    if delimiter == '"""':
        return _multiline_string_end(text, position + 3, closing), True
    return _single_line_string_end(text, position + 1, closing, hashes), False


def _hidden_ranges(text: str) -> list[tuple[int, int]]:
    ranges: list[tuple[int, int]] = []
    position = 0
    while True:
        marker = SWIFT_MARKER.search(text, position)
        if marker is None:
            return ranges
        start = marker.start()
        token = marker[0]
        if token == "//":
            position = _line_comment_end(text, start)
            ranges.append((start, position))
        elif token == "/*":
            position = _block_comment_end(text, start)
            ranges.append((start, position))
        else:
            position, multiline = _string_end(text, start)
            if multiline:
                ranges.append((start, position))


def _mask_comments(text: str) -> str:
    if "//" not in text and "/*" not in text:
        return text
    chars = list(text)
    position = 0
    while True:
        marker = SWIFT_MARKER.search(text, position)
        if marker is None:
            return "".join(chars)
        start = marker.start()
        token = marker[0]
        if token == "//":
            end = _line_comment_end(text, start)
            for idx in range(start, end):
                if chars[idx] != "\n":
                    chars[idx] = " "
            position = end
        elif token == "/*":
            end = _block_comment_end(text, start)
            for idx in range(start, end):
                if chars[idx] != "\n":
                    chars[idx] = " "
            position = end
        else:
            position, _ = _string_end(text, start)


def swift_imports(text):
    hidden = _hidden_ranges(text) if '"""' in text or "/*" in text or "//" in text else []
    scan_text = _mask_comments(text)
    found = []
    i = scan_text.find("import")
    while i >= 0:
        line = scan_text.rfind("\n", 0, i) + 1
        prefix = IMPORT_PREFIX.fullmatch(scan_text, scan_text.rfind(";", line, i) + 1 or line, i)
        if prefix and prefix.start() != line and not scan_text.startswith("import", IMPORT_PREFIX.match(scan_text, line).end()):
            prefix = None
        if prefix:
            m = IMPORT_MODULE.match(scan_text, i + 6)
            if m:
                found.append((i, None, None, m.group(1), prefix.group(1)))
        i = scan_text.find("import", i + 6)
    i = scan_text.find("#")
    while i >= 0:
        if scan_text.startswith(("#if", "#el", "#en"), i):
            line = scan_text.rfind("\n", 0, i) + 1
            if not scan_text[line:i].strip():
                m = DIRECTIVE.match(scan_text, i)
                if m:
                    found.append((i, "#" + m.group(1), m.group(2), None, None))
        i = scan_text.find("#", i + 1)
    found.sort()
    if hidden:
        starts = [start for start, _ in hidden]
        visible = []
        for entry in found:
            index = bisect.bisect_right(starts, entry[0]) - 1
            if index < 0 or entry[0] >= hidden[index][1]:
                visible.append(entry)
        found = visible
    return [entry[1:] for entry in found]


def _walk(top, excluded):
    if os.path.isfile(top):
        if not any(top == e or top.startswith(e + os.sep) for e in excluded):
            yield top
        return
    for directory, dirs, files in os.walk(top):
        dirs[:] = sorted(d for d in dirs if not d.startswith(".") and os.path.join(directory, d) not in excluded)
        for f in sorted(files):
            path = os.path.join(directory, f)
            if f.startswith(".") or path in excluded:
                continue
            yield path


def _read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return None


def _condition(text, defines, flags, platform="macOS"):
    tokens = []
    position = 0
    while position < len(text):
        m = CONDITION_TOKEN.match(text, position)
        if not m:
            return None
        tokens.append(re.sub(r"[ \t]+", "", m.group(1)))
        position = m.end()
        while position < len(text) and text[position].isspace():
            position += 1
    index = [0]

    def atom():
        if index[0] >= len(tokens):
            return None
        token = tokens[index[0]]
        index[0] += 1
        if token == "!":
            value = atom()
            return None if value is None else not value
        if token == "(":
            value = disjunction()
            if index[0] < len(tokens) and tokens[index[0]] == ")":
                index[0] += 1
            return value
        if "(" in token:
            name, argument = token.split("(", 1)
            argument = argument.rstrip(")")
            if name == "os":
                return argument in PLATFORM_OS_NAMES.get(platform, ())
            if name in ("swift", "compiler"):
                match = re.fullmatch(r"(>=|<)(\d+(?:\.\d+)*)", argument)
                if not match:
                    return None
                operator, raw_version = match.groups()
                version = tuple(int(part) for part in raw_version.split("."))
                version = (version + (0, 0))[:3]
                if name == "compiler":
                    toolchain = (6, 2, 0)
                    return (toolchain >= version) if operator == ">=" else (toolchain < version)
                # Language mode may lag behind compiler version; only decide versions guaranteed by Swift 5.10.
                if version <= (5, 10, 0):
                    return operator == ">="
                return None
            if name == "targetEnvironment":
                return False
            return None
        if token == "true":
            return True
        if token == "false":
            return False
        if token in defines:
            return True
        if token in flags:
            return False
        return None

    def conjunction():
        value = atom()
        while index[0] < len(tokens) and tokens[index[0]] == "&&":
            index[0] += 1
            other = atom()
            value = False if value is False or other is False else (True if value and other else None)
        return value

    def disjunction():
        value = conjunction()
        while index[0] < len(tokens) and tokens[index[0]] == "||":
            index[0] += 1
            other = conjunction()
            value = True if value is True or other is True else (False if value is False and other is False else None)
        return value

    return disjunction()


def category(graph, package):
    name = package.dir_name
    if name in HUBS:
        return "hub"
    if name in FOUNDATION:
        return "foundation"
    if name in ENGINE:
        return "engine"
    if name.endswith("XPC"):
        return "xpc"
    if name in shared_core_members(graph):
        return "core"
    if name.endswith("UI") and name not in SHARED_COMPONENTS and has_screens(package):
        return "screen"
    return "feature"


def is_ui_package(package):
    name = package.dir_name
    return name.endswith("UI") and name not in SHARED_COMPONENTS and name not in HUBS


def shared_core_members(graph):
    cached = getattr(graph, "_core_members", None)
    if cached is None:
        cached = set()
        core = graph.packages.get("SharedCore")
        if core is not None:
            for ref in core.ref_elems:
                other = graph.by_dir.get(ref["path"]) if ref["path"] else None
                if other is not None:
                    cached.add(other.dir_name)
        graph._core_members = cached
    return cached


def packages_below(graph, name):
    below, pending = set(), [graph.packages[name]] if name in graph.packages else []
    while pending:
        for ref in pending.pop().ref_elems:
            other = graph.by_dir.get(ref["path"]) if ref["path"] else None
            if other is not None and other.dir_name not in below:
                below.add(other.dir_name)
                pending.append(other)
    return below


def has_screens(package):
    cached = getattr(package, "_has_screens", None)
    if cached is None:
        cached = False
        for target in package.targets.values():
            if target.is_test or not target.directory:
                continue
            folder = os.path.join(target.directory, "Loom")
            if os.path.isdir(folder) and any(f.endswith(".loom") and not f.endswith((".mock.loom", ".test.loom")) for f in os.listdir(folder)):
                cached = True
                break
        package._has_screens = cached
    return cached


def is_ui(graph, dep):
    modules = graph.dependency_provides(dep)
    for module in dep.modules:
        modules = modules | graph.closure(module)
    for module in modules:
        if module in UI_MODULES:
            return True
        owner = graph.targets.get(module)
        if owner is not None and owner.package.dir_name.endswith("UI"):
            return True
    return False


def xcode_product_links(root):
    path = os.path.join(root, "Telegram.xcodeproj", "project.pbxproj")
    text = _read(path)
    if text is None:
        return {}
    products = {}
    for m in re.finditer(r"([0-9A-F]{24}) /\* [^*]* \*/ = \{\s*isa = XCSwiftPackageProductDependency;(.*?)\};", text, re.S):
        name = re.search(r"productName = \"?([^\";]+)\"?;", m.group(2))
        if name:
            products[m.group(1)] = name.group(1)
    links = {}
    for m in re.finditer(r"[0-9A-F]{24} /\* ([^*]*) \*/ = \{\s*isa = PBXNativeTarget;(.*?)\n\t\t\};", text, re.S):
        body = m.group(2)
        name = re.search(r"\n\t\t\tname = \"?([^\";]+)\"?;", body)
        target = name.group(1) if name else m.group(1).strip()
        block = re.search(r"packageProductDependencies = \((.*?)\);", body, re.S)
        if block:
            links[target] = sorted({products[i] for i in re.findall(r"([0-9A-F]{24})", block.group(1)) if i in products})
    return links


def xcode_sources(root):
    text = _read(os.path.join(root, "Telegram.xcodeproj", "project.pbxproj"))
    if text is None or not re.search(r"^\s*objects = \{", text, re.M):
        return [], {}
    objects = loads(text)["objects"]
    parents = {child: key for key, value in objects.items() for child in value.get("children", [])}

    def place(key):
        value = objects[key]
        tree, path = value.get("sourceTree"), value.get("path", "")
        if tree == "SOURCE_ROOT" or (tree == "<group>" and key not in parents):
            return path
        above = place(parents[key]) if tree == "<group>" else None
        return None if above is None else os.path.normpath(os.path.join(above, path))

    files = {key: place(key) for key, value in objects.items()
             if value.get("isa") == "PBXFileReference" and value.get("path", "").endswith(".swift") and (key in parents or value.get("sourceTree") == "SOURCE_ROOT")}
    targets = {}
    for value in objects.values():
        if value.get("isa") == "PBXNativeTarget":
            builds = [build for phase in value.get("buildPhases", []) if objects[phase].get("isa") == "PBXSourcesBuildPhase" for build in objects[phase].get("files", [])]
            targets[value["name"]] = sorted({path for build in builds for path in [files.get(objects.get(build, {}).get("fileRef"))] if path})
    return sorted(filter(None, files.values())), targets


def check_xcode_sources(graph, links, add):
    try:
        files, targets = xcode_sources(graph.root)
    except (OpenStepPlistError, KeyError) as error:
        graph.errors.append(f"Telegram.xcodeproj/project.pbxproj: {error}")
        return
    for path in files:
        if not os.path.isfile(os.path.join(graph.root, path)):
            add("missing_source", "Telegram.xcodeproj", path)
    for target in SHARE_EXTENSION_TARGETS:
        products = links.get(target, [])
        linked = {name for package in graph.packages.values() for product in products for name in package.products.get(product, ())}
        reached = set().union(*(graph.provided(name) | graph.closure(name) for name in linked))
        for path in targets.get(target, []):
            source = os.path.join(graph.root, path)
            scanned = SimpleNamespace(defines={"SHARE"}, imports={}, exports=set())
            graph._scan_swift(scanned, source, _read(source) or "", graph.flags - {"SHARE"})
            for module, info in scanned.imports.items():
                if module in graph.known_modules and module not in reached and not info["optional"]:
                    add("share_import", target, f"{path} -> {module}", {"module": module, "file": path})


def lottie_engine_path(graph, products):
    pending = deque()
    for product in products:
        modules = {name for package in graph.packages.values() for name in package.products.get(product, ())}
        for module in sorted(modules or {product}):
            pending.append([product] if module == product else [product, module])
    seen = set()
    while pending:
        path = pending.popleft()
        module = path[-1]
        if module == "TLottie":
            return path
        if module in seen:
            continue
        seen.add(module)
        target = graph.targets.get(module)
        if target is None:
            continue
        for setting in _elems_values(target.call.arg("linkerSettings")):
            if isinstance(setting, Call) and setting.name == "linkedLibrary" and setting.arg(None) == "tlottie":
                return path + ["libtlottie"]
        for dep in target.dependencies:
            for child in sorted(dep.modules):
                pending.append(path + [child])
    return None


def analyze(root, fanout_limit=FANOUT_LIMIT):
    started = time.time()
    graph = Graph(root)
    found = {rule: {} for rule in RULES}
    edges = {}
    fanout = []
    exempt = {}
    details = {}

    def add(rule, source, item, detail=None):
        found[rule].setdefault(source, set()).add(item)
        if detail:
            details[(rule, source, item)] = detail

    members = shared_core_members(graph)
    for package in sorted(graph.packages.values(), key=lambda p: p.dir_name):
        if not graph.linted(package):
            continue
        kind = category(graph, package)
        check_package_declarations(graph, package, members, add)
        for target in package.targets.values():
            if target.kind in ("plugin", "binary", "system", "macro"):
                continue
            provided_all = set()
            for dep in target.dependencies:
                provided_all |= graph.dependency_provides(dep)
            if target.swift:
                imported = set(target.imports)
                for dep in target.dependencies if not target.partial and target.name not in UMBRELLAS else []:
                    provides = graph.dependency_provides(dep)
                    if not provides & imported:
                        add("unused", target.name, dep.name, {"package": package.rel})
                closure = None
                for module, info in sorted(target.imports.items()):
                    if info["optional"] or module == target.name or module in provided_all or module not in graph.known_modules:
                        continue
                    owner = graph.targets.get(module)
                    if owner is not None and owner.is_test:
                        continue
                    if closure is None:
                        closure = graph.target_closure(target)
                    reach = True if module in closure else (None if closure - graph.known_targets else False)
                    add("undeclared", target.name, module, {"package": package.rel, "file": info["file"], "transitive": reach,
                                                           "suggest": suggest_declaration(graph, package, module)})
            if target.is_test:
                continue
            cross = [dep for dep in target.dependencies if dep.kind != "local" and dep.package is not package]
            edges[target.name] = {dep.name for dep in cross}
            if len(target.dependencies) > fanout_limit and target.name not in UMBRELLAS:
                fanout.append((len(target.dependencies), target.name, package.rel))
            for dep in cross:
                other = dep.package
                other_kind = category(graph, other) if other is not None else "external"
                if kind == "screen" and other_kind == "screen":
                    add("screen_to_screen", target.name, dep.name, {"package": package.rel})
                if other is not None and is_ui_package(package) and is_ui_package(other):
                    add("ui_to_ui", target.name, dep.name, {"package": package.rel})
                if kind == "hub" and other_kind in ("feature", "screen"):
                    add("hub_feature", target.name, dep.name, {"package": package.rel})
                if kind == "foundation" and is_ui(graph, dep):
                    add("foundation_ui", target.name, dep.name, {"package": package.rel})
                if kind == "xpc" and is_ui(graph, dep):
                    add("xpc_ui", target.name, dep.name, {"package": package.rel})
                if dep.name.endswith("Share") and not target.name.endswith("Share"):
                    add("share_product", target.name, dep.name, {"package": package.rel})
                if edge_exempt(graph, package, kind, target, dep, other_kind):
                    exempt.setdefault(target.name, set()).add(dep.name)
    links = xcode_product_links(graph.root)
    check_xcode_sources(graph, links, add)
    for target, products in links.items():
        if target == "Telegram" or target in SHARE_EXTENSION_TARGETS:
            path = lottie_engine_path(graph, products)
            if path:
                add("lottie_isolation", target, path[-1], {"path": [target] + path})
        if target in SHARE_EXTENSION_TARGETS:
            continue
        for product in products:
            if product.endswith("Share"):
                add("share_product", f"Telegram.xcodeproj:{target}", product, {"package": "Telegram.xcodeproj"})
    for package in graph.packages.values():
        if not graph.linted(package) or not package.rel.startswith("packages/"):
            continue
        size = package_lines(package, graph.checkout_links)
        if 0 < size < SMALL_PACKAGE_LINES:
            add("small_package", package.dir_name, SMALL_PACKAGE, {"package": package.rel, "lines": size})
    for cycle in package_cycles(graph):
        add("cycle", cycle[0], " -> ".join(cycle + [cycle[0]]), {"package": "packages"})
    hub_dependents = {}
    for hub in HUBS:
        users = set()
        for package in graph.packages.values():
            if package.dir_name == hub:
                continue
            for target in package.targets.values():
                if target.is_test:
                    continue
                if any(dep.package is not None and dep.package.dir_name == hub for dep in target.dependencies):
                    users.add(package.dir_name)
        hub_dependents[hub] = len(users)
    return {"graph": graph, "found": found, "edges": edges, "exempt": exempt, "fanout": sorted(fanout, reverse=True), "fanout_limit": fanout_limit,
            "details": details, "hub_dependents": hub_dependents, "seconds": time.time() - started}


def package_lines(package, checkout_links):
    total = 0
    for target in package.targets.values():
        if target.is_test or not target.directory or not os.path.isdir(target.directory):
            continue
        for directory, dirs, files in os.walk(target.directory):
            dirs[:] = [d for d in dirs if not d.startswith(".")]
            for name in files:
                if not (name.endswith(".swift") and not name.startswith("Strings+") or name.endswith(".loom")):
                    continue
                path = os.path.join(directory, name)
                source = checkout_links.get(path, path)
                if source and os.path.isfile(source):
                    with open(source, encoding="utf-8", errors="replace") as fh:
                        total += sum(1 for _ in fh)
    return total


def check_package_declarations(graph, package, members, add):
    used = set()
    for target in package.targets.values():
        for dep in target.dependencies:
            if dep.kind == "product":
                used.add(_ref_name(package, dep.package_ref))
        for plugin in _elems_values(target.call.arg("plugins")):
            if isinstance(plugin, Call) and isinstance(plugin.arg("package"), str):
                used.add(_ref_name(package, plugin.arg("package")))
    paths = [ref["path"] for ref in package.ref_elems if ref["path"]]
    for ref in package.ref_elems:
        if ref["name"] not in used:
            add("unused", f"{package.dir_name} (package)", ref["name"], {"package": package.rel})
    for path in sorted(set(paths)):
        if paths.count(path) > 1:
            add("duplicate", package.dir_name, report_path(path, package.directory), {"package": package.rel})
    for target in package.targets.values():
        seen = {}
        for dep in target.dependencies:
            key = (dep.kind, dep.name, _ref_name(package, dep.package_ref) if dep.package_ref else None)
            seen[key] = seen.get(key, 0) + 1
        for (kind, name, ref), count in sorted(seen.items(), key=lambda item: str(item[0])):
            if count > 1:
                add("duplicate", target.name, name, {"package": package.rel})
    if package.dir_name == "SharedCore" or package.dir_name in members or package.dir_name in STANDALONE or package.dir_name in packages_below(graph, "SharedCore"):
        return
    member_refs = {ref["name"] for ref in package.ref_elems if ref["path"] and graph.by_dir.get(ref["path"]) is not None
                   and graph.by_dir[ref["path"]].dir_name in members}
    member_refs |= {ref["name"] for ref in package.ref_elems if ref["path"] in graph.core_external_paths}
    inside = graph.closure("SharedCore")
    for target in package.targets.values():
        umbrella = any(dep.name in UMBRELLAS for dep in target.dependencies)
        for dep in target.dependencies:
            if dep.kind == "product" and _ref_name(package, dep.package_ref) in member_refs and dep.modules and dep.modules <= inside:
                add("core_member", target.name, dep.name, {"package": package.rel, "redundant": umbrella})


def suggest_declaration(graph, package, module):
    core = graph.packages.get("SharedCore")
    if package.dir_name not in shared_core_members(graph) and package.dir_name != "SharedCore" and core is not None:
        if module in graph.closure("SharedCore"):
            return "SharedCore"
    owner = graph.targets.get(module)
    if owner is not None:
        for product, targets in owner.package.products.items():
            if module in targets:
                return product
    return module


def edge_exempt(graph, package, kind, target, dep, other_kind):
    if kind not in ("hub", "foundation", "core", "xpc") and (other_kind in ("hub", "engine") or dep.name in UMBRELLAS):
        return True
    reachable = graph.target_closure(target, skip=dep)
    return bool(dep.modules) and dep.modules <= reachable


def package_cycles(graph):
    adjacency = {}
    for package in graph.packages.values():
        if not graph.linted(package):
            continue
        out = set()
        for target in package.targets.values():
            if target.is_test:
                continue
            for dep in target.dependencies:
                if dep.package is not None and dep.package is not package and graph.linted(dep.package):
                    out.add(dep.package.dir_name)
        adjacency[package.dir_name] = sorted(out)
    index = {}
    low = {}
    stack = []
    on_stack = set()
    cycles = []
    counter = [0]

    def visit(node):
        work = [(node, iter(adjacency.get(node, [])))]
        index[node] = low[node] = counter[0]
        counter[0] += 1
        stack.append(node)
        on_stack.add(node)
        while work:
            current, children = work[-1]
            advanced = False
            for child in children:
                if child not in index:
                    index[child] = low[child] = counter[0]
                    counter[0] += 1
                    stack.append(child)
                    on_stack.add(child)
                    work.append((child, iter(adjacency.get(child, []))))
                    advanced = True
                    break
                if child in on_stack:
                    low[current] = min(low[current], index[child])
            if advanced:
                continue
            work.pop()
            if work:
                low[work[-1][0]] = min(low[work[-1][0]], low[current])
            if low[current] == index[current]:
                component = []
                while True:
                    member = stack.pop()
                    on_stack.discard(member)
                    component.append(member)
                    if member == current:
                        break
                if len(component) > 1:
                    cycles.append(sorted(component))

    for node in sorted(adjacency):
        if node not in index:
            visit(node)
    return cycles


def write_grouped_json(path, data):
    lines = ["{"]
    keys = list(data)
    for number, key in enumerate(keys):
        value = data[key]
        tail = "," if number + 1 < len(keys) else ""
        if isinstance(value, dict) and value and all(isinstance(v, list) for v in value.values()):
            lines.append(f"  {json.dumps(key)}: {{")
            inner = sorted(value)
            for n, k in enumerate(inner):
                lines.append(f"    {json.dumps(k)}: {json.dumps(sorted(value[k]))}{',' if n + 1 < len(inner) else ''}")
            lines.append("  }" + tail)
        elif isinstance(value, dict) and value:
            lines.append(f"  {json.dumps(key)}: {{")
            inner = sorted(value)
            for n, k in enumerate(inner):
                lines.append(f"    {json.dumps(k)}: {json.dumps(value[k], ensure_ascii=False)}{',' if n + 1 < len(inner) else ''}")
            lines.append("  }" + tail)
        else:
            lines.append(f"  {json.dumps(key)}: {json.dumps(value)}{tail}")
    lines.append("}")
    with open(path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")


def flatten(groups):
    return {(source, item) for source, items in groups.items() for item in items}


def allowed_pairs(allow):
    return {tuple(key.split(" -> ", 1)) for key in allow if " -> " in key}


def evaluate_state(result, baseline, allow):
    found = result["found"]
    allowed = allowed_pairs(allow)
    new = {}
    stale = {}
    for rule in BASELINED:
        current = flatten(found[rule])
        known = flatten(baseline.get(rule, {}))
        exempt_pairs = allowed if rule == "unused" else ({pair for pair in allowed if pair[1] == SMALL_PACKAGE} if rule == "small_package" else set())
        new[rule] = sorted(current - known - exempt_pairs) if rule != "small_package" or rule in baseline else []
        stale[rule] = sorted(known - current)
    for rule in ("lottie_isolation", "missing_source", "share_import"):
        new[rule] = sorted(flatten(found[rule]))
    current_edges = flatten(result["edges"])
    known_edges = flatten(baseline.get("edges", {}))
    exempt = flatten(result["exempt"])
    new["new_edge"] = sorted(current_edges - known_edges - exempt - allowed)
    stale["allow"] = sorted(" -> ".join(pair) for pair in allowed - current_edges - flatten(found["unused"]) - flatten(found["small_package"]))
    return new, stale


def allow_errors(allow):
    if not isinstance(allow, dict):
        return [f"{ALLOW} must be a JSON object of \"Target -> Product\": \"reason\" entries"]
    errors = []
    for key, reason in sorted(allow.items()):
        if " -> " not in key:
            errors.append(f"{ALLOW}: \"{key}\" is not \"Target -> Product\"")
        elif not isinstance(reason, str) or not reason.strip() or "\n" in reason:
            errors.append(f"{ALLOW}: \"{key}\" needs a one-line reason")
    return errors


def describe(rule, source, item, result):
    detail = result["details"].get((rule, source, item), {})
    where = detail.get("package", "")
    if rule == "unused" and source.endswith(" (package)"):
        return f"{where}: Package.swift declares the package {item}, but no target or plugin uses it"
    if rule == "unused":
        return (f"{where}: {source} declares {item}, but no file imports it (or a module it re-exports); remove it, or if it is "
                f"there only for linking add \"{source} -> {item}\": \"<one-line reason>\" to {ALLOW}")
    if rule == "undeclared":
        how = {True: "reachable only through other dependencies", None: "not declared by any package under packages/ it depends on (maybe through a submodule package)",
               False: "not in its dependency graph at all"}[detail.get("transitive")]
        suggestion = detail.get("suggest") or item
        verb = f"declare {suggestion}" if suggestion != item else f"declare {item}"
        return f"{where}: {source} imports {item} ({detail.get('file')}), {how}; {verb} or remove the import"
    if rule == "screen_to_screen":
        return f"{where}: screen package target {source} depends on screen package {item}; open it through LoomScreens.open, FeatureNavigationHooks or a hooks struct"
    if rule == "ui_to_ui":
        return (f"{where}: UI target {source} depends on UI package {item}; a *UI package depends only on hubs and the shared components "
                f"({', '.join(SHARED_COMPONENTS)}); open other features through LoomScreens.open, FeatureNavigationHooks or a hooks struct, "
                f"or move the shared code into a package that isn't a *UI package")
    if rule == "hub_feature":
        return f"{where}: hub target {source} depends on {item}; move the code out of the hub or invert it with a hooks struct"
    if rule == "foundation_ui":
        return f"{where}: foundation target {source} depends on {item}, which pulls in UI"
    if rule == "xpc_ui":
        return f"{where}: XPC target {source} depends on {item}, which pulls in UI"
    if rule == "lottie_isolation":
        return f"{' -> '.join(detail['path'])}: link LottieRenderXPC here and keep the engine in LottieRenderService"
    if rule == "share_product":
        return f"{where}: {source} uses {item}; *Share products are for the share extension only"
    if rule == "missing_source":
        return f"{source} names {item}, which doesn't exist; remove the file from the project too"
    if rule == "share_import":
        return f"{detail['file']}: {source} compiles this file and doesn't link {detail['module']}; put the import and the code that needs it under #if !SHARE"
    if rule == "core_member":
        if detail.get("redundant"):
            return f"{where}: {source} declares {item} next to SharedCore, which already provides it; remove it (tools/lint-deps --fix-unused)"
        return f"{where}: {source} declares {item}, which lives inside SharedCore; depend on SharedCore and import {item} through it"
    if rule == "duplicate":
        return f"{where}: {source} declares {item} more than once"
    if rule == "cycle":
        return f"package cycle {item}"
    if rule == "small_package":
        return (f"{where}: {source} has {detail.get('lines')} lines of Swift and Loom, under {SMALL_PACKAGE_LINES}; every package adds time to every build, "
                f"even a no-op one, so put the code in the package that uses it, or add \"{source} -> {SMALL_PACKAGE}\": \"<one-line reason>\" to {ALLOW}")
    if rule == "new_edge":
        return f"new dependency {source} -> {item}: remove it, or add \"{source} -> {item}\": \"<one-line reason>\" to {ALLOW}"
    return f"{source}: {item}"


def report_json(result, new, stale, baseline):
    found = result["found"]
    out = {
        "seconds": round(result["seconds"], 3),
        "packages": len(result["graph"].packages),
        "targets": sum(len(p.targets) for p in result["graph"].packages.values()),
        "edges": sum(len(v) for v in result["edges"].values()),
        "errors": result["graph"].errors,
        "rules": {},
        "fanout": [{"target": t, "package": p, "dependencies": n} for n, t, p in result["fanout"]],
        "fanout_limit": result["fanout_limit"],
        "warnings": warnings(result, baseline, False),
        "hub_dependents": result["hub_dependents"],
        "hub_dependents_baseline": baseline.get("hub_dependents", {}),
        "stale": stale,
    }
    for rule in RULES:
        entries = []
        source = found.get(rule, {})
        for s in sorted(source):
            for item in sorted(source[s]):
                detail = result["details"].get((rule, s, item), {})
                entries.append({"source": s, "item": item, **detail})
        out["rules"][rule] = {"title": RULES[rule], "all": entries if rule != "new_edge" else [],
                              "new": [{"source": s, "item": i, "message": describe(rule, s, i, result)} for s, i in new.get(rule, [])]}
    return out


def warnings(result, baseline, growth_only):
    lines = []
    known_fanout = baseline.get("fanout", {})
    limit = result["fanout_limit"]
    for n, target, path in result["fanout"]:
        grew = n > known_fanout.get(target, limit)
        if grew or (not growth_only and len(lines) < 10):
            suffix = f", was {known_fanout[target]}" if grew and target in known_fanout else ""
            lines.append(f"fan-out: {target} ({path}) declares {n} dependencies (budget {limit}{suffix})")
    known = baseline.get("hub_dependents", {})
    for hub, count in sorted(result["hub_dependents"].items()):
        if hub in known and count > known[hub]:
            lines.append(f"hub growth: {count} packages depend on {hub} (baseline {known[hub]}); keep feature code out of the hubs")
    return lines


def print_human(result, new, stale, baseline, verbose, ci):
    graph = result["graph"]
    found = result["found"]
    targets = sum(len(p.targets) for p in graph.packages.values())
    edge_count = sum(len(v) for v in result["edges"].values())
    print(f"lint-deps: {len(graph.packages)} packages, {targets} targets, {edge_count} cross-package edges in {result['seconds']:.1f} s")
    for error in graph.errors:
        print(f"error: {error}")
    if not ci or verbose:
        for rule in RULES:
            total = len(flatten(found.get(rule, {}))) if rule != "new_edge" else len(new["new_edge"])
            print(f"  {RULES[rule]:<48} {total:>4}  new {len(new.get(rule, [])):>3}")
    if verbose:
        for rule in BASELINED:
            entries = sorted(flatten(found[rule]))
            if entries:
                print(f"\n{RULES[rule]}:")
                for source, item in entries:
                    print(f"  {describe(rule, source, item, result)}")
    any_new = any(new.get(rule) for rule in RULES)
    if any_new:
        print("\nNew violations (not in tools/lint-deps.baseline.json):")
        for rule in RULES:
            for source, item in new.get(rule, []):
                print(f"  [{rule}] {describe(rule, source, item, result)}")
    fixed = sum(len(v) for k, v in stale.items() if k != "allow")
    if fixed:
        print(f"\n{fixed} baseline entries are fixed; run tools/lint-deps --update-baseline to shrink the baseline")
    if stale.get("allow"):
        print(f"stale entries in {ALLOW}: {', '.join(stale['allow'])}")
    lines = warnings(result, baseline, ci and not verbose)
    if lines:
        print("\nWarnings (not failures):")
        for line in lines:
            print(f"  {line}")
    if not any_new and not graph.errors:
        print("deps ok")


def update_baseline(root, result, baseline, allow, accept_new):
    found = result["found"]
    allowed = allowed_pairs(allow)
    data = {}
    for rule in BASELINED:
        if rule == "small_package" and rule not in baseline:
            continue
        current = flatten(found[rule])
        if not accept_new:
            current &= flatten(baseline.get(rule, {}))
        elif rule in ("unused", "small_package"):
            current -= allowed
        data[rule] = _group(current)
    current_edges = flatten(result["edges"])
    if accept_new:
        kept = current_edges - allowed
    else:
        kept = current_edges & (flatten(baseline.get("edges", {})) | flatten(result["exempt"]))
    data["edges"] = _group(kept)
    data["hub_dependents"] = {hub: count for hub, count in sorted(result["hub_dependents"].items())}
    data["fanout"] = {target: n for n, target, _ in sorted(result["fanout"], key=lambda entry: entry[1])}
    write_grouped_json(os.path.join(root, BASELINE), data)
    needed = current_edges - kept
    for rule in ("unused", "small_package"):
        needed.update(flatten(found[rule]) - flatten(data.get(rule, {})))
    remaining = {key: reason for key, reason in allow.items() if tuple(key.split(" -> ", 1)) in needed}
    if remaining != allow:
        write_grouped_json(os.path.join(root, ALLOW), remaining)
    return data


def _group(pairs):
    grouped = {}
    for source, item in pairs:
        grouped.setdefault(source, []).append(item)
    return {k: sorted(v) for k, v in sorted(grouped.items())}


def removal_span(text, span):
    start, end = span
    i = end
    while i < len(text) and text[i] in " \t":
        i += 1
    if i < len(text) and text[i] == ",":
        i += 1
        trailing = True
    else:
        trailing = False
    j = i
    while j < len(text) and text[j] in " \t":
        j += 1
    line_start = text.rfind("\n", 0, start) + 1
    only_on_line = text[line_start:start].strip() == "" and (j >= len(text) or text[j] == "\n")
    if only_on_line:
        return line_start, j + 1 if j < len(text) else j
    if trailing:
        return start, j
    k = start
    while k > 0 and text[k - 1] in " \t":
        k -= 1
    if k > 0 and text[k - 1] == ",":
        return k - 1, end
    return start, end


def merge_spans(spans, text):
    merged = []
    for start, end in sorted(spans):
        if merged and start <= merged[-1][1]:
            merged[-1] = (merged[-1][0], max(merged[-1][1], end))
        else:
            merged.append((start, end))
    tidy = []
    for start, end in merged:
        after = end
        while after < len(text) and text[after] in " \t":
            after += 1
        before = start
        while before > 0 and text[before - 1] in " \t":
            before -= 1
        if "\n" not in text[start:end] and after < len(text) and text[after] in ")]" and before > 0 and text[before - 1] == ",":
            start, end = before - 1, after
        tidy.append((start, end))
    return tidy


def removable_pairs(result):
    pairs = flatten(result["found"]["unused"])
    for (rule, source, item), detail in result["details"].items():
        if rule == "core_member" and detail.get("redundant"):
            pairs.add((source, item))
    return pairs


def declared_dependencies(text, platform="macOS", portable=False, architecture="arm64"):
    env = evaluate(text, platform=platform, portable=portable, architecture=architecture)
    call = env.get("package")
    out = {}
    if not isinstance(call, Call):
        return out
    for elem in _elems(call.arg("targets")):
        if isinstance(elem.value, Call):
            names = []
            for dep in _elems_values(elem.value.arg("dependencies")):
                if isinstance(dep, str):
                    names.append(dep)
                elif isinstance(dep, Call) and isinstance(dep.arg("name"), str):
                    names.append(dep.arg("name"))
            out[elem.value.arg("name")] = sorted(names)
    out[" packages"] = sorted(str(dep.arg("name") or dep.arg("path")) for dep in _elems_values(call.arg("dependencies")) if isinstance(dep, Call))
    return out


def fix_unused(root, result, include_tests, only_packages):
    graph = result["graph"]
    wanted = removable_pairs(result)
    diffs = []
    skipped = []
    platform_views = [
        (f"{platform} ({architecture})", platform, True,
         Graph(root, platform=platform, portable=True, architecture=architecture))
        for platform in ("Linux", "Windows") for architecture in ("x86_64", "arm64")
    ] + [
        ("macOS (portable)", "macOS", True, Graph(root, platform="macOS", portable=True)),
    ]

    def editable(target):
        return target.kind == "regular" or include_tests

    def link_only(dep):
        if dep.package is None:
            return "a submodule package, maybe needed only for linking"
        owners = [graph.targets.get(module) for module in dep.modules]
        if owners and all(owner is not None and not owner.swift for owner in owners):
            return "a C/ObjC library, maybe needed only for linking"
        return None

    def used_on_other_platform(package, target, dep):
        if dep.platforms is None or not dep.platforms <= set(SUPPORTED_PLATFORMS):
            return "has an unsupported platform condition"
        for label, platform, _, pgraph in platform_views:
            ppkg = pgraph.packages.get(package.dir_name)
            if ppkg is None:
                if any(err.startswith(f"{package.rel}/Package.swift:") for err in pgraph.errors):
                    return f"manifest could not be evaluated for {label}"
                continue
            ptarget = ppkg.targets.get(target.name)
            if ptarget is None:
                continue
            if ptarget.partial:
                return f"target has partial imports on {label}"
            imported = set(ptarget.imports)
            for pdep in ptarget.dependencies:
                if pdep.name != dep.name or not pdep.is_on(platform):
                    continue
                if dep.elem.origin is not None and pdep.elem.origin is not None and pdep.elem.origin != dep.elem.origin:
                    continue
                if not ptarget.swift:
                    return f"still used on {label}"
                needed = pgraph.dependency_provides(pdep) & imported
                if not needed:
                    continue
                if result["details"].get(("core_member", target.name, dep.name), {}).get("redundant"):
                    covered = set()
                    for other in ptarget.dependencies:
                        if other is pdep or not other.is_on(platform):
                            continue
                        covered |= pgraph.dependency_provides(other)
                    if needed <= covered:
                        continue
                return f"still used on {label}"
        return None

    def origin_needed_on_other_platform(package, origin, mac_users):
        mac_pairs = {(t.name, d.name) for t, d in mac_users}
        for label, platform, _, pgraph in platform_views:
            ppkg = pgraph.packages.get(package.dir_name)
            if ppkg is None:
                if any(err.startswith(f"{package.rel}/Package.swift:") for err in pgraph.errors):
                    return f"manifest could not be evaluated for {label}"
                continue
            for ptarget in ppkg.targets.values():
                for pdep in ptarget.dependencies:
                    if pdep.elem.origin != origin or not pdep.is_on(platform):
                        continue
                    if (ptarget.name, pdep.name) not in mac_pairs:
                        return f"the same entry is still used on {label} by {ptarget.name}"
        return None

    def ref_needed_on_other_platform(package, name, spans):
        for _, _, _, pgraph in platform_views:
            ppkg = pgraph.packages.get(package.dir_name)
            if ppkg is None:
                if any(err.startswith(f"{package.rel}/Package.swift:") for err in pgraph.errors):
                    return True
                continue
            if _plugin_uses(ppkg, {name}):
                return True
            for ptarget in ppkg.targets.values():
                for pdep in ptarget.dependencies:
                    if pdep.elem.origin not in spans and pdep.kind == "product" and _ref_name(ppkg, pdep.package_ref) == name:
                        return True
        return False

    for package in sorted(graph.packages.values(), key=lambda p: p.dir_name):
        if not graph.linted(package) or (only_packages and package.dir_name not in only_packages):
            continue
        all_elems = [(target, dep) for target in package.targets.values() for dep in target.dependencies]
        removable = {}
        for target, dep in all_elems:
            if (target.name, dep.name) not in wanted or not editable(target):
                continue
            if dep.elem.origin is None:
                skipped.append(f"{package.rel}: {target.name} -> {dep.name} (not a literal entry)")
                continue
            reason = link_only(dep)
            if reason:
                skipped.append(f"{package.rel}: {target.name} -> {dep.name} ({reason}; remove it by hand)")
                continue
            platform_reason = used_on_other_platform(package, target, dep)
            if platform_reason:
                skipped.append(f"{package.rel}: {target.name} -> {dep.name} ({platform_reason})")
                continue
            removable.setdefault(dep.elem.origin, []).append((target, dep))
        spans = []
        expected = {}
        removed_refs = set()
        for origin, users in removable.items():
            sharing = [(t, d) for t, d in all_elems if d.elem.origin == origin]
            if any((t.name, d.name) not in wanted or not editable(t) for t, d in sharing):
                for target, dep in users:
                    skipped.append(f"{package.rel}: {target.name} -> {dep.name} (the same entry is still used by another target)")
                continue
            other_origin_reason = origin_needed_on_other_platform(package, origin, users)
            if other_origin_reason:
                for target, dep in users:
                    skipped.append(f"{package.rel}: {target.name} -> {dep.name} ({other_origin_reason})")
                continue
            ref_origins = [r for r in package.ref_elems if r["elem"].origin == origin]
            names = {r["name"] for r in ref_origins}
            if names:
                remaining = [d for t, d in all_elems if d.elem.origin != origin and d.kind == "product" and _ref_name(package, d.package_ref) in names]
                if remaining or _plugin_uses(package, names) or any(ref_needed_on_other_platform(package, n, {origin}) for n in names):
                    for target, dep in users:
                        skipped.append(f"{package.rel}: {target.name} -> {dep.name} (its deps entry also declares a package still in use)")
                    continue
            spans.append(origin)
            expected.setdefault(" packages", []).extend(sorted(names))
            for target, dep in users:
                expected.setdefault(target.name, []).append(dep.name)
                if dep.kind == "product":
                    removed_refs.add(_ref_name(package, dep.package_ref))
        unused_refs = {item for source, item in flatten(result["found"]["unused"]) if source == f"{package.dir_name} (package)"}
        for name in sorted(n for n in removed_refs | unused_refs if n):
            still = [d for t, d in all_elems if d.elem.origin not in spans and d.kind == "product" and _ref_name(package, d.package_ref) == name]
            if still or _plugin_uses(package, {name}) or ref_needed_on_other_platform(package, name, set(spans)):
                continue
            for ref in package.ref_elems:
                if ref["name"] != name or ref["elem"].origin is None or ref["elem"].origin in spans:
                    continue
                if not [d for t, d in all_elems if d.elem.origin == ref["elem"].origin]:
                    spans.append(ref["elem"].origin)
                    expected.setdefault(" packages", []).append(name)
        if not spans:
            continue
        text = package.text
        new_text = text
        for start, end in reversed(merge_spans((removal_span(text, span) for span in spans), text)):
            new_text = new_text[:start] + new_text[end:]
        try:
            before = declared_dependencies(text)
            after = declared_dependencies(new_text)
            for _, platform, portable, pgraph in platform_views:
                declared_dependencies(new_text, platform=platform, portable=portable, architecture=pgraph.architecture)
        except ManifestError as error:
            skipped.append(f"{package.rel}: the edit would not parse ({error})")
            continue
        for name, deps in before.items():
            left = list(deps)
            for removed in expected.get(name, []):
                if name == " packages":
                    left = [d for d in left if d != removed]
                elif removed in left:
                    left.remove(removed)
            if sorted(left) != after.get(name, []):
                skipped.append(f"{package.rel}: the edit changed more than intended in {name.strip() or 'package dependencies'}; fix it by hand")
                break
        else:
            rel = report_path(package.manifest, root)
            diffs.append("".join(difflib.unified_diff(text.splitlines(True), new_text.splitlines(True), f"a/{rel}", f"b/{rel}")))
            with open(package.manifest, "w", encoding="utf-8") as fh:
                fh.write(new_text)
    return diffs, skipped


def _ref_name(package, name):
    ref = package.ref(name)
    return ref["name"] if ref else name


def _plugin_uses(package, names):
    for target in package.targets.values():
        for plugin in _elems_values(target.call.arg("plugins")):
            if isinstance(plugin, Call) and plugin.arg("package") in names:
                return True
    return False


def main(argv):
    import argparse
    parser = argparse.ArgumentParser(prog="tools/lint-deps", description="Dependency rules for packages/*/Package.swift")
    parser.add_argument("--root", default=os.path.dirname(os.path.dirname(os.path.abspath(__file__))), help="repository root (default: this checkout)")
    parser.add_argument("--ci", action="store_true", help="terse output; exit 1 on new violations")
    parser.add_argument("--json", action="store_true", help="machine-readable report")
    parser.add_argument("--all", action="store_true", help="also list every baselined violation")
    parser.add_argument("--fix-unused", action="store_true", help="remove unused literal declarations from the manifests and print a diff")
    parser.add_argument("--include-tests", action="store_true", help="with --fix-unused: also edit test targets")
    parser.add_argument("--package", action="append", default=[], help="with --fix-unused: only these packages")
    parser.add_argument("--fanout", type=int, default=FANOUT_LIMIT, help=f"direct dependencies a target may declare before a warning (default {FANOUT_LIMIT})")
    parser.add_argument("--update-baseline", action="store_true", help="drop fixed entries from the baseline and prune stale allow entries")
    parser.add_argument("--accept-new", action="store_true", help="with --update-baseline: also record new violations (owner review)")
    args = parser.parse_args(argv)
    root = os.path.abspath(args.root)
    result = analyze(root, args.fanout)
    try:
        baseline = load_json(os.path.join(root, BASELINE), {})
        allow = load_json(os.path.join(root, ALLOW), {})
    except ValueError as error:
        print(f"error: {error}")
        return 1
    if result["graph"].errors and (args.fix_unused or args.update_baseline):
        for error in result["graph"].errors:
            print(f"error: {error}")
        print("refusing to edit manifests or the baseline while a manifest can't be read")
        return 1
    if args.fix_unused:
        diffs, skipped = fix_unused(root, result, args.include_tests, set(args.package))
        for diff in diffs:
            sys.stdout.write(diff)
        for line in skipped:
            print(f"skipped: {line}")
        print(f"{len(diffs)} manifests changed" + ("; now run tools/lint-deps --update-baseline" if diffs else ""))
        return 0
    errors = allow_errors(allow)
    if errors:
        result["graph"].errors.extend(errors)
        allow = {}
    if args.update_baseline and not errors:
        update_baseline(root, result, baseline, allow, args.accept_new)
        baseline = load_json(os.path.join(root, BASELINE), {})
        allow = load_json(os.path.join(root, ALLOW), {})
    new, stale = evaluate_state(result, baseline, allow)
    if args.json:
        json.dump(report_json(result, new, stale, baseline), sys.stdout, indent=2)
        print()
    else:
        print_human(result, new, stale, baseline, args.all, args.ci)
    failed = bool(result["graph"].errors) or any(new.get(rule) for rule in RULES)
    return 1 if failed else 0
