import marshal
import os
import re
import select
import subprocess
import threading
import time

from tgdocs_modules import LIBRARIES_PATH, bound_classes

STRINGS_PATH = "Telegram-Mac/en.lproj/Localizable.strings"
CODE_PATHS = ["packages", "Telegram-Mac", "TelegramShare", "tools", ":(exclude)packages/*/Sources/*/Strings+*.swift"]
APP_DATA_PATHS = ["packages/TelegramCoreBackend/Sources", "*/LoomAppData*.swift", ":(exclude)*/Tests/*"]
HOST_PATHS = ["packages/*/Sources/*.swift"]
LINE_WIDTH = 200
GREP_TIMEOUT_SECONDS = 20
STRING_ENTRY = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', re.M)
ESCAPE = re.compile(r"\\(.?)")
IDENTIFIER = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
PLURAL_FORM = re.compile(r"_(?:ZeroValueHolder|zero|one|two|few|many|other)$")
SUBMODULE_SEARCH = (("packages/Loom", ["Sources", "Tests"]), ("tools/agent-harness", ["Sources", "App", "Tests"]),
                    ("submodules/telegram-ios", ["submodules/TelegramCore/Sources", "submodules/Postbox/Sources", "submodules/TelegramApi/Sources"]))


def shorten(line):
    line = line.rstrip("\r\n")
    return line if len(line) <= LINE_WIDTH else line[: LINE_WIDTH - 1] + "…"


def run_grep(root, arguments, paths, limit=12, directory=None, prefix=""):
    cwd = os.path.join(root, directory) if directory else root
    command = ["git", "-C", cwd, "-c", "core.quotePath=false", "grep", "-n", "-I", "--no-column", "--no-color"] + arguments + ["--"] + paths
    try:
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError:
        return None
    return process, limit, prefix


def read_grep_lines(process, limit):
    lines = []
    if os.name == "nt":
        timer = threading.Timer(GREP_TIMEOUT_SECONDS, process.kill)
        timer.start()
        try:
            for line in process.stdout:
                lines.append(line.removesuffix(b"\n"))
                if len(lines) > limit:
                    break
        finally:
            timer.cancel()
            timer.join()
        return lines
    buffer = b""
    fd = process.stdout.fileno()
    deadline = time.monotonic() + GREP_TIMEOUT_SECONDS
    while len(lines) <= limit:
        while b"\n" in buffer and len(lines) <= limit:
            raw, buffer = buffer.split(b"\n", 1)
            lines.append(raw)
        if len(lines) > limit:
            break
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            break
        ready, _, _ = select.select([fd], [], [], remaining)
        if not ready:
            break
        chunk = os.read(fd, 65536)
        if not chunk:
            if buffer:
                lines.append(buffer)
            break
        buffer += chunk
    return lines


def stop_grep(process):
    if process.poll() is None:
        process.kill()
    process.stdout.close()
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()


def collect(started):
    results = []
    for entry in started:
        if entry is None:
            results.append(([], False))
            continue
        process, limit, prefix = entry
        try:
            raw_lines = read_grep_lines(process, limit)
        finally:
            stop_grep(process)
        more = len(raw_lines) > limit
        lines = [prefix + shorten(raw.decode("utf-8", "replace")) for raw in raw_lines[:limit]]
        results.append((lines, more))
    return results


def grep(root, arguments, paths=None, limit=12, submodules=False):
    started = [run_grep(root, arguments, paths or CODE_PATHS, limit)]
    if submodules:
        for directory, subpaths in SUBMODULE_SEARCH:
            if os.path.exists(os.path.join(root, directory, ".git")):
                started.append(run_grep(root, arguments, subpaths, limit, directory=directory, prefix=directory + "/"))
    lines = []
    more = False
    for found, truncated in collect(started):
        lines.extend(found)
        more = more or truncated
    return lines, more


def strings_table(root):
    from tgdocs_core import load_cache, save_cache, mtime, INDEX_VERSION, ROOT
    stamp = mtime(os.path.join(root, STRINGS_PATH))
    cached = load_cache("strings.marshal")
    if cached is not None and cached.get("stamp") == stamp:
        return cached["table"]
    try:
        with open(os.path.join(root, STRINGS_PATH), "rb") as handle:
            text = handle.read().decode("utf-16")
    except (OSError, UnicodeDecodeError):
        return {}
    table = {}
    for match in STRING_ENTRY.finditer(text):
        table[match.group(1)] = match.group(2)
    save_cache("strings.marshal", {"version": INDEX_VERSION, "root": ROOT, "stamp": stamp, "table": table})
    return table


def owner(data, path):
    best = None
    for name, module in data["modules"].items():
        prefix = module["path"].rstrip("/") + "/"
        if path.startswith(prefix) and (best is None or len(prefix) > len(data["modules"][best]["path"]) + 1):
            best = name
    return best


def accessor_usages(root, key):
    paths = ["packages/*/Strings+*.swift", "Telegram-Mac/Strings+Telegram.swift",
             "TelegramShare/Strings+TelegramShare.swift", "tools/agent-harness/Packages/*/Strings+*.swift"]
    lines, _ = grep(root, ["--recurse-submodules", "-F", 'key: "%s"' % key], paths, limit=20)
    results = []
    for line in lines:
        path, number = line.split(":", 2)[:2]
        try:
            with open(os.path.join(root, path), encoding="utf-8") as handle:
                source = handle.read().split("\n")
        except OSError:
            continue
        index = int(number) - 1
        member = re.search(r"static (?:var|func) (\w+|`\w+`)", source[index])
        if not member:
            continue
        names = [member.group(1)]
        indent = len(source[index]) - len(source[index].lstrip())
        for previous in range(index - 1, -1, -1):
            text = source[previous]
            stripped = text.lstrip()
            current = len(text) - len(stripped)
            if stripped.startswith("enum ") and current < indent:
                names.insert(0, stripped.split()[1])
                indent = current
                if current == 0:
                    break
        if names and names[0] == "L":
            names = names[1:]
        results.append((path, ".".join(names)))
    return results


def screen_result(root, data, screen_id):
    for name, module in data["modules"].items():
        info = module.get("loom", {}).get(screen_id)
        if not info:
            continue
        lines = ["%s  (module %s)" % (info["path"], name)]
        base = info["path"][:-5]
        for suffix in (".test.loom", ".mock.json", ".mock.loom"):
            if os.path.isfile(os.path.join(root, base + suffix)):
                lines.append("%s%s  (fixture)" % (base, suffix))
        if info.get("presentation"):
            lines.append("presentation: %s" % info["presentation"])
        hosts, more = grep(root, ["-F", '"%s"' % screen_id], ["*.swift"], limit=10)
        sections = [{"title": "Screen %s" % screen_id, "lines": lines}]
        if hosts:
            sections.append({"title": "Hosts, registrations and callers (Swift)", "lines": hosts + (["…"] if more else [])})
        libraries = data.get("libraries", {})
        library_lines = []
        for imported in info.get("imports", []):
            if imported in ("ui", "navigate", "account"):
                library_lines.append("%s — app-wide library, implemented in telegramLoomLibraries (Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift)" % imported)
            elif imported == "telegram":
                library_lines.append("telegram — the TelegramEngine bindings (docs/loom/engine/telegram-api.md)")
            elif imported == "store":
                library_lines.append("store — the document's own key-value data (docs/loom/engine/storage.md)")
            elif imported in libraries:
                library = libraries[imported]
                library_lines.append("%s — declared %s:%d" % (imported, LIBRARIES_PATH, library["line"]))
                implementations = sorted({path for module in data["modules"].values() for path in module.get("implemented", {}).get(imported, [])})
                if implementations:
                    library_lines.append("    implemented in " + ", ".join(implementations[:4]))
            else:
                library_lines.append("%s — a .loom module or engine library (tgdocs search %s)" % (imported, imported))
        if library_lines:
            sections.append({"title": "Libraries it imports", "lines": library_lines})
        tests = data.get("flow_tests", {}).get(screen_id, [])
        if tests:
            sections.append({"title": "Flow tests", "lines": tests[:6]})
        return sections
    return None


def library_result(root, data, query):
    libraries = data.get("libraries", {})
    if "." in query:
        library_name, function_name = query.split(".", 1)
    else:
        library_name, function_name = query, None
    library = libraries.get(library_name)
    if library is None:
        return None
    lines = []
    if function_name:
        match = [f for f in library["functions"] if f[0] == function_name]
        if not match:
            return None
        function = match[0]
        lines.append("%s:%d  %s.%s(%s) %s, access %s" % (LIBRARIES_PATH, function[5], library_name, function[0], function[1], function[2], function[3]))
        lines.append("    " + function[4][:300])
        qualified = "%s.%s" % (library_name, function_name)
        typed_pattern = r"\.bind\." + re.escape(qualified) + r"([^[:alnum:]_]|$)"
        typed, _ = grep(root, ["-E", typed_pattern], ["*.swift"], limit=8)
        legacy, _ = grep(root, ["-F", '"%s"' % qualified], ["*.swift"], limit=8)
        handled = []
        case_name, host = function[6:8]
        if case_name:
            handler_pattern = r"case (([^:()]|\([^()]*\))*, )?(let |var )?\." + re.escape(case_name) + r"([^[:alnum:]_.]|$)"
            handled, _ = grep(root, ["-E", handler_pattern], HOST_PATHS if host else APP_DATA_PATHS, limit=8)
        implementations = list(dict.fromkeys(handled + typed + legacy))[:8]
        callers, more = grep(root, ["-F", "%s.%s(" % (library_name, function_name)], ["*.loom"], limit=10)
        sections = [{"title": "Loom library function %s.%s" % (library_name, function_name), "lines": lines}]
        if implementations:
            sections.append({"title": "Implementation (Swift)", "lines": implementations})
        if callers:
            sections.append({"title": "Callers (.loom)", "lines": callers + (["…"] if more else [])})
        return sections
    lines.append("%s:%d  LoomTelegramLibraries.%s — %s" % (LIBRARIES_PATH, library["line"], library["symbol"], library["summary"][:240]))
    lines.append("functions: " + ", ".join(f[0] for f in library["functions"][:40]))
    if library.get("binding"):
        match = bound_classes(data, {library_name: library}, root).get(library_name)
        if match:
            lines.append("Bound class: %s (%s)" % (library["binding"], match[1]))
    implementations = sorted({path for module in data["modules"].values() for path in module.get("implemented", {}).get(library_name, [])})
    sections = [{"title": "Loom library %s" % library_name, "lines": lines}]
    if implementations:
        sections.append({"title": "Implemented in", "lines": implementations[:8]})
    importers, more = grep(root, ["-l", "-E", "^import %s$" % library_name], ["*.loom"], limit=10)
    if importers:
        sections.append({"title": "Documents that import it", "lines": importers + (["…"] if more else [])})
    return sections


def hook_result(root, data, query):
    sections = []
    for module in data["modules"].values():
        for hook in module.get("hooks", []):
            if hook[0] == query:
                lines = ["%s:%d  (module %s)" % (hook[1], hook[2], module["name"])]
                installer = data.get("installers", {}).get(query)
                if installer:
                    lines.append("installed at %s:%d" % (installer[0], installer[1]))
                sections.append({"title": "Hooks %s" % query, "lines": lines})
        for action in module.get("actions", []):
            if action[0] == query or action[1] == query:
                lines = ["AppAction .%s (\"%s\") declared %s:%d  (module %s)" % (action[0], action[1], action[2], action[3], module["name"])]
                registration = data.get("action_registrations", {}).get(action[0])
                if registration:
                    lines.append("registered at %s:%d" % (registration[0], registration[1]))
                callers, _ = grep(root, ["-F", ".%s" % action[0]], ["packages/*.swift"], limit=6)
                lines.extend("caller " + c for c in callers if ":%d:" % action[3] not in c)
                sections.append({"title": "App action %s" % action[0], "lines": lines})
    return sections or None


def key_patterns(key):
    patterns = ["-e", '"%s"' % key]
    if PLURAL_FORM.search(key):
        patterns += ["-e", 'l10nPlural("%s"' % PLURAL_FORM.sub("", key)]
    return patterns


def key_result(root, key, value):
    sections = [{"title": "String key %s" % key, "lines": ['"%s" = "%s"  (%s)' % (key, shorten(value), STRINGS_PATH)]}]
    loom, more = grep(root, ["-F"] + key_patterns(key), ["*.loom"], limit=8)
    if loom:
        sections.append({"title": "Used in .loom", "lines": loom + (["…"] if more else [])})
    accessor_lines = []
    for path, accessor in accessor_usages(root, key)[:6]:
        target_dir = os.path.dirname(path)
        usages, more = grep(root, ["--recurse-submodules", "-F", "-w", "L.%s" % accessor], [target_dir], limit=5)
        accessor_lines.append("L.%s  (generated in %s)" % (accessor, path))
        accessor_lines.extend("    " + usage for usage in usages)
    if accessor_lines:
        sections.append({"title": "Swift accessors and usages", "lines": accessor_lines})
    other, _ = grep(root, ["-F", '"%s"' % key], ["*.swift", ":(exclude)*Strings+*.swift"], limit=6)
    if other:
        sections.append({"title": "Other Swift references (keys passed as data)", "lines": other})
    if len(sections) == 1:
        prefix = key.rsplit(".", 1)[0]
        guess, _ = grep(root, ["-F", prefix + "."], ["*.loom", "*.swift", ":(exclude)*Strings+*.swift"], limit=6)
        sections.append({"title": "No literal use; keys with the prefix %s (built at run time?)" % prefix, "lines": guess or ["none"]})
    return sections


def visible_text(value):
    return ESCAPE.sub(lambda match: "\n" if match[1] == "n" else match[1], value).lower().strip()


def text_result(root, table, text):
    lowered = visible_text(text)
    visible = {key: visible_text(value) for key, value in table.items()}
    exact = [key for key, value in visible.items() if value == lowered]
    partial = [key for key, value in visible.items() if lowered in value and key not in exact] if len(lowered) > 2 else []
    keys = (sorted(exact) + sorted(partial, key=len))[:4]
    if not keys:
        return None
    sections = []
    for key in keys[:2]:
        sections.extend(key_result(root, key, table[key]))
    if len(keys) > 2:
        sections.append({"title": "Other keys with this text", "lines": ['"%s" = "%s"' % (k, shorten(table[k])) for k in keys[2:]]})
    return sections


def identifier_result(root, data, name):
    escaped = re.escape(name)
    declaration = re.compile(r"(?:^|[^\w.])(?:@interface|NS_(?:ENUM|OPTIONS)\(\w+,|(?<!@)class|struct|enum|protocol|actor|typealias|extension|func|var|let|case)\s+(?:%s\b|`%s`)" % (escaped, escaped))
    mentions, _ = grep(root, ["-w", "-F", name], ["*.swift", "*.m", "*.h", "*.c", "*.mm"], limit=4000, submodules=True)
    lines = [line for line in mentions if declaration.search(line.split(":", 2)[-1])]
    more = len(lines) > 14
    lines = lines[:14]
    if not lines:
        lines = mentions[:10]
        more = len(mentions) > 10
        if not lines:
            return None
        title = "No declaration found; mentions"
    else:
        title = "Declarations of %s" % name
    sections = [{"title": title, "lines": lines + (["…"] if more else [])}]
    first = lines[0].split(":", 1)[0]
    module = owner(data, first)
    if module:
        test_hits = sorted({line.split(":", 1)[0] for line in mentions if "/Tests/" in line.split(":", 1)[0]})
        details = ["module %s (tgdocs module %s)" % (module, module)]
        if test_hits:
            details.append("tests mentioning it: " + ", ".join(os.path.basename(t) for t in test_hits[:8]))
        sections.append({"title": "Owner", "lines": details})
    return sections


def path_result(root, data, query):
    match = re.match(r"^(.+?)(?::(\d+))?$", query)
    if not match:
        return None
    path, line = match.groups()
    full = os.path.join(root, path)
    if not os.path.exists(full):
        return None
    module = None
    for resolve in (os.path.abspath, os.path.realpath):
        try:
            relative = os.path.relpath(resolve(full), resolve(root))
        except ValueError:
            continue
        module = owner(data, relative.replace(os.sep, "/"))
        if module:
            break
    lines = ["%s%s" % (path, (":" + line) if line else "") + (("  (module %s; tgdocs module %s)" % (module, module)) if module else "")]
    if line and os.path.isfile(full):
        try:
            import tgdocs_core
            text = tgdocs_core.read_text(full)
            source = (text or "").replace("\r\n", "\n").split("\n")
            number = int(line)
            for index in range(max(1, number - 3), min(len(source), number + 3) + 1):
                lines.append("%5d%s %s" % (index, ">" if index == number else " ", shorten(source[index - 1])))
        except OSError:
            pass
    return [{"title": "Path", "lines": lines}]


def where(root, query, data):
    query = query.strip().strip("\"'")
    sections = []
    kinds = []
    if "/" in query or os.sep in query or re.search(r":\d+$", query):
        found = path_result(root, data, query)
        if found:
            sections += found
            kinds.append("path")
    if not sections and re.match(r"^[a-z][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+)+$", query):
        found = screen_result(root, data, query)
        if found:
            sections += found
            kinds.append("screen")
    if not sections and re.match(r"^[a-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)?$", query):
        found = library_result(root, data, query)
        if found:
            sections += found
            kinds.append("library")
    if not sections and IDENTIFIER.match(query) or re.match(r"^[a-zA-Z]+\.[a-zA-Z]+$", query) and not sections:
        found = hook_result(root, data, query)
        if found:
            sections += found
            kinds.append("hook")
    table = None
    if not sections and re.match(r"^[A-Za-z][A-Za-z0-9_.\-]*$", query):
        table = strings_table(root)
        if query in table:
            sections += key_result(root, query, table[query])
            kinds.append("string key")
    if not sections and query.endswith(":") and re.match(r"^[a-z][a-z0-9-]*:$", query):
        lines, more = grep(root, ["-F", '"%s' % query], ["*.swift", "*.loom"], limit=12)
        if lines:
            sections.append({"title": "Media prefix %s factories and uses" % query, "lines": lines + (["…"] if more else [])})
            kinds.append("media prefix")
    if not sections and IDENTIFIER.match(query):
        found = identifier_result(root, data, query)
        if found:
            sections += found
            kinds.append("symbol")
    if not sections:
        if table is None:
            table = strings_table(root)
        found = text_result(root, table, query)
        if found:
            sections += found
            kinds.append("ui text")
    if not sections:
        lines, more = grep(root, ["-i", "-F", "-e", query], limit=15)
        if lines:
            sections.append({"title": "Text matches", "lines": lines + (["…"] if more else [])})
            kinds.append("text")
    return {"query": query, "found": bool(sections), "kinds": kinds, "sections": sections}


def render(result):
    if not result["found"]:
        return "Nothing found for %r. Try `tgdocs search %s`." % (result["query"], result["query"])
    out = []
    for section in result["sections"]:
        out.append("## " + section["title"])
        out.extend(section["lines"])
        out.append("")
    return "\n".join(out).rstrip()
