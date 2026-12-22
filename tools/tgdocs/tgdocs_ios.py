import os
import re
import select
import subprocess
import time

IOS_STRINGS = "Telegram/Telegram-iOS/en.lproj/Localizable.strings"
STRING_ENTRY = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', re.M)
IOS_PLURAL = re.compile(r"^(.*?)_(0|1|2|3_10|many|any)$")
MAC_PLURAL = re.compile(r"^(.*?)_(zero|one|two|few|many|other)$")
ACCESSOR_PREFIX = re.compile(r"^(?:[A-Za-z_][A-Za-z0-9_]*\.)*strings\.")
STRINGS_USE = re.compile(r"\bstrings\.([A-Z][A-Za-z0-9_]*)")
PLACEHOLDER = re.compile(r"%(?:\d+\$)?(?:@|l?l?d|l?u|\.?\d*f|s)|\{[a-z_]+\}")
IDENTIFIER = re.compile(r"^[A-Z][A-Za-z0-9_]*$")
LINE_WIDTH = 190
GREP_TIMEOUT_SECONDS = 20
CACHE_NAME = "ios.marshal"
IOS_CACHE_VERSION = 3

WEAK = {"chat", "message", "peer", "telegram", "list", "controller", "screen"}
GENERIC = set("""node item itemnode component components screen controller view content contentnode bubble impl sources ui container
panel display async layout base presentation context impl implementation state model entry entries arguments interaction
cell header footer helper helpers utils util manager common legacy new v2 swift""".split())

SYNONYMS = {
    "peerinfo": ["profile", "peerinfo"],
    "stargift": ["gift", "stargift"],
    "gift": ["gift"],
    "itemlist": ["settings"],
    "story": ["stories", "story"],
    "chatlist": ["chatlist"],
    "contextmenu": ["menu"],
    "premium": ["premium", "boost"],
    "star": ["stars"],
    "call": ["calls"],
    "groupcall": ["groupcall", "calls"],
    "reaction": ["reactions"],
    "sticker": ["stickers", "entertainment"],
    "emoji": ["emoji", "entertainment"],
    "attachment": ["attach"],
    "webapp": ["webapp", "browser"],
    "theme": ["theme", "appearance"],
    "passcode": ["passcode"],
    "channel": ["channel"],
    "boost": ["boost"],
}

PATTERNS = [
    (re.compile(r"\bItemListController\b|\bItemListControllerState\("), "ItemList settings screen: port it as a Loom settings document (Card, Row, SwitchRow) with a per-screen library; docs/PORTING_FROM_IOS.md#screens"),
    (re.compile(r"\bChatMessageBubbleContentNode\b"), "Chat bubble content node: on macOS a ChatCompact*Item plus a drawn chat.history.drawn.* row; tgdocs how \"add a message kind\"; docs/PORTING_FROM_IOS.md#chat-history-and-bubbles"),
    (re.compile(r"\bChatMessageItemView\b|\bChatMessageBubbleItemNode\b"), "Chat history item node: macOS rows are ChatHistoryMessageRow / ChatCompact*Item in packages/ChatUI; docs/PORTING_FROM_IOS.md#chat-history-and-bubbles"),
    (re.compile(r"\bViewControllerComponentContainer\b|:\s*(?:Combined)?Component\b|\bComponentView<"), "ComponentFlow component: port the layout as a Loom document or a prelude component, the update(...) logic as state and library calls; docs/PORTING_FROM_IOS.md#screens"),
    (re.compile(r"\bListViewItemNode\b"), "ListView row node: a keyed row in a Loom List (for ... key ...); docs/PORTING_FROM_IOS.md#screens"),
    (re.compile(r"\bcontainerLayoutUpdated\("), "ViewController + display node: the node's layout becomes the document's stacks; containerLayoutUpdated transitions become .animation/withAnimation; docs/PORTING_FROM_IOS.md#animation"),
    (re.compile(r"\bContextController\b|\bContextMenuActionItem\b"), "Context menu: macOS right-click menus (ui.menu / ContextMenu); docs/PORTING_FROM_IOS.md#input-and-platform-differences"),
    (re.compile(r"\bappConfiguration\b|\bAppConfiguration\b"), "Reads server flags (appConfiguration): read the same keys through TelegramCore on macOS, keep the defaults; docs/PORTING_FROM_IOS.md#server-flags-and-limits"),
    (re.compile(r"\bUIPanGestureRecognizer\b|\bUISwipe|\bUILongPressGestureRecognizer\b"), "Touch gestures: map to hover, click, right-click, scroll or keyboard on macOS; docs/PORTING_FROM_IOS.md#input-and-platform-differences"),
]


def shorten(line, width=LINE_WIDTH):
    line = line.rstrip("\n")
    return line if len(line) <= width else line[: width - 1] + "…"


def main_checkout(root):
    try:
        with open(os.path.join(root, ".git")) as handle:
            text = handle.read().strip()
    except (OSError, UnicodeDecodeError):
        return None
    if not text.startswith("gitdir:"):
        return None
    gitdir = os.path.normpath(os.path.join(root, text[7:].strip()))
    marker = os.sep + "worktrees" + os.sep
    if marker in gitdir:
        return os.path.dirname(gitdir.rpartition(marker)[0])
    return None


def locate(root):
    candidates = []
    env = os.environ.get("TGDOCS_IOS")
    if env == "none":
        return None, None
    if env:
        candidates.append((os.path.abspath(env), "TGDOCS_IOS"))
    candidates.append((os.path.join(root, "submodules/telegram-ios"), "submodule"))
    main = main_checkout(root)
    if main:
        candidates.append((os.path.join(main, "submodules/telegram-ios"), "main checkout"))
    for path, source in candidates:
        if os.path.isfile(os.path.join(path, IOS_STRINGS)) and os.path.isdir(os.path.join(path, "submodules")):
            return path, source
    return None, None


def git(directory, *arguments):
    try:
        result = subprocess.run(["git", "-C", directory] + list(arguments), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return ""
    return result.stdout.decode("utf-8", "replace")


def pinned_sha(root):
    line = git(root, "ls-tree", "HEAD", "submodules/telegram-ios").split()
    return line[2] if len(line) > 2 else ""


def read_strings(path, encoding=None):
    try:
        with open(path, "rb") as handle:
            data = handle.read()
    except OSError:
        return {}
    if encoding is None:
        encoding = "utf-16" if data[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8"
    text = data.decode(encoding, "replace")
    table = {}
    for match in STRING_ENTRY.finditer(text):
        table[match.group(1)] = match.group(2)
    return table


def camel_words(name):
    return [part.lower() for part in re.findall(r"[A-Z]+(?=[A-Z][a-z])|[A-Z]?[a-z]+|[A-Z]+|[0-9]+", name)]


def path_tokens(path):
    parts = path.split("/")
    if parts[0] == "submodules":
        parts = parts[1:]
    words = []
    for part in parts:
        if part in ("Sources", "Components", "TelegramUI", "Public", "Private"):
            continue
        stem = part.rsplit(".", 1)[0]
        words.extend(camel_words(stem))
        words.append(stem.lower())
    return " ".join(sorted(set(words)))


def ios_module(path):
    if "/Sources/" in path:
        return path.split("/Sources/")[0]
    return os.path.dirname(path)


def load(root, cache):
    from tgdocs_core import load_cache, save_cache, mtime, INDEX_VERSION
    ios, source = locate(root)
    if ios is None:
        return None
    head = git(ios, "rev-parse", "HEAD").strip()
    stamp = mtime(os.path.join(ios, IOS_STRINGS))
    cached = load_cache(CACHE_NAME) if cache else None
    if cached is not None and cached.get("ios") == ios and cached.get("head") == head and cached.get("stamp") == stamp and cached.get("ios_version") == IOS_CACHE_VERSION:
        cached["source"] = source
        return cached
    strings = read_strings(os.path.join(ios, IOS_STRINGS), "utf-8")
    files = [line for line in git(ios, "ls-files", "-z", "--", "*.swift", "*.m", "*.mm", "*.h").split("\0") if line]
    swift = [path for path in files if path.endswith(".swift") and not path.startswith(("third-party/", "build-system/"))]
    guides = [line for line in git(ios, "ls-files", "-z", "--", "*CLAUDE.md", "*AGENTS.md", "docs/*.md", "docs/**/*.md").split("\0") if line]
    data = {
        "version": INDEX_VERSION,
        "root": root,
        "ios": ios,
        "head": head,
        "stamp": stamp,
        "ios_version": IOS_CACHE_VERSION,
        "strings": strings,
        "files": swift,
        "tokens": [path_tokens(path) for path in swift],
        "guides": [g for g in guides if not g.startswith(("third-party/", "docs/superpowers/"))],
    }
    if cache:
        save_cache(CACHE_NAME, data)
    data["source"] = source
    return data


def accessor_key(strings, name):
    name = ACCESSOR_PREFIX.sub("", name.strip())
    if name in strings:
        return name
    dotted = name.replace("_", ".")
    candidates = [k for k in (name, dotted) if k in strings]
    if candidates:
        return candidates[0]
    for suffix in ("_any", "_1"):
        for base in (name, dotted):
            if base + suffix in strings:
                return base + suffix
    for key in strings:
        base = IOS_PLURAL.match(key)
        plain = base.group(1) if base else key
        if plain.replace(".", "_") == name:
            return key
    return None


def accessor_name(key):
    match = IOS_PLURAL.match(key)
    base = match.group(1) if match else key
    return base.replace(".", "_")


def normalize_value(value):
    value = PLACEHOLDER.sub("%", value.replace("\\n", " "))
    return re.sub(r"\s+", " ", value).strip().strip(".:!").lower()


def mac_index(mac_table):
    by_value = {}
    for key, value in mac_table.items():
        by_value.setdefault(normalize_value(value), []).append(key)
    return by_value


def key_words(key):
    from tgdocs_core import stem
    words = set()
    for part in re.split(r"[._]", key):
        words.update(stem(word) for word in camel_words(part))
    return words - {"title", "text", "the", "any", "other", "one"}


KEY_VOCABULARY = {"conversation": ["chat", "message"], "peerinfo": ["profile"], "itemlist": ["settings"], "notification": ["service"],
                  "stories": ["story"], "story": ["stories"]}


def rank_mac_keys(ios_key, keys, context=()):
    wanted = key_words(ios_key) | set(context)
    for word in list(wanted):
        wanted.update(KEY_VOCABULARY.get(word, []))

    def score(key):
        words = key_words(key)
        return len(wanted & words) - 0.25 * len(words - wanted)
    return sorted(keys, key=lambda k: (-score(k), len(k)))


def mac_keys_for(ios_key, ios_strings, mac_table, by_value, context=()):
    found = []
    match = IOS_PLURAL.match(ios_key)
    base = match.group(1) if match else ios_key
    if ios_key in mac_table:
        found.append((ios_key, "same key"))
    elif base + "_other" in mac_table:
        found.append((base + "_other", "same key, plural (_one/_other)"))
    elif base in mac_table:
        found.append((base, "same key without the plural suffix"))
    values = [ios_strings.get(ios_key, "")]
    if match:
        values = [ios_strings.get(base + "_" + suffix, "") for suffix in ("any", "1", "many", "2")]
    for value in values:
        if not value:
            continue
        same = [k for k in by_value.get(normalize_value(value), []) if not k.startswith("_NS")]
        for key in rank_mac_keys(ios_key, same, context)[:4]:
            if key not in [f[0] for f in found]:
                found.append((key, "same English text"))
        if len(found) >= 3:
            break
    return found[:4]


def read_grep_lines(process, limit):
    lines = []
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


def grep_command(directory):
    return ["git", "-C", directory, "-c", "core.quotePath=false", "grep", "--no-color"]


def ios_grep(data, arguments, limit=10, paths=("*.swift",)):
    command = grep_command(data["ios"]) + ["-n", "-I"] + arguments + ["--"] + list(paths) + [":(exclude)third-party", ":(exclude)build-system"]
    try:
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError:
        return [], False
    try:
        raw_lines = read_grep_lines(process, limit)
    finally:
        stop_grep(process)
    more = len(raw_lines) > limit
    lines = [shorten("submodules/telegram-ios/" + raw.decode("utf-8", "replace").strip())
             for raw in raw_lines[:limit]]
    return lines, more


def strip_prefix(path):
    return path[len("submodules/telegram-ios/"):] if path.startswith("submodules/telegram-ios/") else path


def nearest_guides(data, paths, limit=3):
    guides = [g for g in data["guides"] if g.endswith(("CLAUDE.md", "AGENTS.md")) and "/" in g]
    found = []
    for path in paths:
        path = strip_prefix(path)
        best = sorted((g for g in guides if path.startswith(os.path.dirname(g) + "/")), key=lambda g: -len(g))
        for guide in best[:1]:
            if guide not in found:
                found.append(guide)
    return ["submodules/telegram-ios/" + g for g in found[:limit]]


def ios_key_section(data, key, mac_table, by_value):
    strings = data["strings"]
    accessor = accessor_name(key)
    lines = ['"%s" = "%s"  (accessor strings.%s)' % (key, shorten(strings[key], 120), accessor)]
    match = IOS_PLURAL.match(key)
    if match:
        forms = [k for k in strings if IOS_PLURAL.match(k) and IOS_PLURAL.match(k).group(1) == match.group(1)]
        lines.append("plural forms: " + ", ".join(sorted(forms)) + "  (macOS uses _one and _other)")
    uses, more = ios_grep(data, ["-w", "-F", accessor], limit=8)
    sections = [{"title": "iOS string %s" % key, "lines": lines}]
    if uses:
        sections.append({"title": "iOS uses", "lines": uses + (["…"] if more else [])})
    return sections, [u.split(":", 1)[0] for u in uses]


def mac_key_sections(root, mac_matches, mac_table, budget_keys=1):
    import tgdocs_where as tw
    sections = []
    if not mac_matches:
        return sections
    lines = ['%s  (%s): "%s"' % (key, why, shorten(mac_table.get(key, ""), 100)) for key, why in mac_matches]
    sections.append({"title": "macOS string", "lines": lines})
    for key, _ in mac_matches[:budget_keys]:
        plural = MAC_PLURAL.match(key)
        if plural and plural.group(2) != "other" and plural.group(1) + "_other" in mac_table:
            key = plural.group(1) + "_other"
        for section in tw.key_result(root, key, mac_table[key])[1:]:
            if section["title"].startswith("No literal use"):
                sections.append({"title": "macOS: uses of %s" % key, "lines": ["no literal use in .loom or Swift (a key built at run time, or unused)"]})
                continue
            section = dict(section)
            section["title"] = "macOS: " + section["title"]
            section["lines"] = section["lines"][:8]
            sections.append(section)
    return sections


def file_strings(data, ios_path, mac_table, by_value, limit=10):
    try:
        with open(os.path.join(data["ios"], ios_path), encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    except OSError:
        return [], ""
    seen = []
    for name in STRINGS_USE.findall(text):
        if name not in seen:
            seen.append(name)
    lines = []
    for name in seen[:limit]:
        key = accessor_key(data["strings"], name)
        if key is None:
            continue
        mac = mac_keys_for(key, data["strings"], mac_table, by_value)
        target = ", ".join("%s (%s)" % (k, why) for k, why in mac[:2]) if mac else "none: add a key"
        lines.append('%s = "%s" → macOS %s' % (key, shorten(data["strings"][key], 60), target))
    if len(seen) > limit:
        lines.append("… %d more strings.* accessors in the file" % (len(seen) - limit))
    return lines, text


def hints_for(text):
    out = []
    for pattern, hint in PATTERNS:
        if pattern.search(text):
            out.append(hint)
    return out[:3]


def feature_words(text, drop_weak=True):
    from tgdocs_core import STOP, stem
    words = []
    for raw in re.findall(r"[A-Za-z][A-Za-z0-9]*", text):
        parts = camel_words(raw) if not raw.islower() else [raw.lower()]
        for part in parts:
            word = stem(part)
            if len(word) < 3 or word in STOP or word in GENERIC or word in words:
                continue
            words.append(word)
    strong = [w for w in words if w not in WEAK]
    return strong if drop_weak and strong else words


def expand(words):
    out = list(words)
    for first, second in zip(words, words[1:]):
        compound = first + second
        for synonym in SYNONYMS.get(compound, []):
            if synonym not in out:
                out.append(synonym)
    for word in words:
        for synonym in SYNONYMS.get(word, []):
            if synonym not in out:
                out.append(synonym)
    return out


SKIP_PATHS = ("Telegram/WatchApp/", "Tests/", "submodules/TelegramUI/Tests/")


def score_paths(data, words, limit=8):
    if not words:
        return []
    ranked = []
    files = data["files"]
    tokens = data["tokens"]
    for index, token_text in enumerate(tokens):
        path = files[index]
        if path.startswith(SKIP_PATHS) or re.search(r"Tests?/", path):
            continue
        token_set = token_text.split(" ")
        matched = 0
        for word in words:
            if word in token_set or any(t.startswith(word) for t in token_set if len(word) >= 4):
                matched += 1
        if matched == 0:
            continue
        base = os.path.basename(path).rsplit(".", 1)[0].lower()
        in_base = sum(1 for word in words if word in base)
        shared = 1 if path.startswith(("submodules/TelegramCore/", "submodules/Postbox/")) else 0
        ranked.append((matched, in_base, -shared, -len(path), path))
    ranked.sort(reverse=True)
    best = ranked[0][0] if ranked else 0
    return [r[4] for r in ranked if r[0] >= max(1, best - (1 if len(words) > 2 else 0))][:limit]


ALL_CAPS = re.compile(r"^[A-Z0-9_]+$")


def ios_string_search(data, phrase, words, limit=6):
    strings = data["strings"]
    lowered = phrase.lower().strip()
    every = feature_words(phrase, drop_weak=False)
    scored = []
    for key, value in strings.items():
        if ALL_CAPS.match(key) or not value.strip():
            continue
        low = value.lower()
        words_in_key = key_words(key)
        in_key = sum(1 for w in every if w in words_in_key)
        strong = all(w in words_in_key for w in words)
        if low == lowered:
            rank = 0
        elif len(lowered) > 3 and lowered in low:
            rank = 1
        elif words and strong and in_key >= min(2, len(every)):
            rank = 2
        else:
            continue
        scored.append((rank, -in_key, len(value), len(key), key))
    scored.sort()
    unique = []
    names = set()
    for item in scored:
        key = item[4]
        base = accessor_name(key)
        if base in names:
            continue
        names.add(base)
        unique.append(key)
        if len(unique) >= limit:
            break
    return unique, [item[4] for item in scored if item[0] == 2]


def key_prefixes(keys, words, limit=3):
    counts = {}
    for key in keys:
        if "." not in key:
            continue
        prefix = key.rsplit(".", 1)[0]
        topical = any(w in key_words(prefix) for w in words)
        if not topical and prefix.count(".") < 1:
            continue
        counts[prefix] = counts.get(prefix, 0) + (2 if topical else 1)
    ranked = sorted(counts.items(), key=lambda item: (-item[1], len(item[0])))
    return [prefix for prefix, count in ranked if count >= 2][:limit], counts


def files_using_prefix(data, prefix, limit=6):
    accessor = prefix.replace(".", "_") + "_"
    command = grep_command(data["ios"]) + ["-c", "-F", accessor, "--", "*.swift", ":(exclude)third-party"]
    try:
        output = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=20).stdout.decode("utf-8", "replace")
    except (OSError, subprocess.SubprocessError):
        return []
    counted = []
    for line in output.split("\n"):
        if ":" not in line:
            continue
        path, count = line.rsplit(":", 1)
        if path.endswith("PresentationStrings.swift") or not count.isdigit():
            continue
        counted.append((int(count), path))
    counted.sort(key=lambda item: (-item[0], item[1]))
    return counted[:limit]


AREAS = {"chat": "ChatUI", "chatlist": "ChatListUI", "peerinfo": "PeerInfoUI", "settings": "SettingsUI", "premium": "PremiumUI",
         "stories": "StoriesUI", "story": "StoriesUI", "calls": "CallsUI", "call": "CallsUI", "gift": "StarsUI", "stars": "StarsUI",
         "wallet": "WalletUI", "gallery": "GalleryUI", "media": "GalleryUI"}


def area_modules(paths, words):
    found = {}
    for path in paths:
        parts = strip_prefix(path).split("/")
        for part in parts[:-1]:
            low = part.lower()
            for key, module in AREAS.items():
                if (low == key or low.startswith(key)) and module not in found:
                    found[module] = 1.0
    for word in words:
        if word in AREAS and AREAS[word] not in found:
            found[AREAS[word]] = 0.5
    return found


def mac_counterparts(data, words, limit=8, areas=None):
    from tgdocs_core import stem
    if not words:
        return []
    areas = areas or {}
    wanted = expand(words)
    results = []
    for name, module in data["modules"].items():
        if module.get("kind") in ("lab",):
            continue
        bonus = areas.get(name, 0)
        name_words = set(camel_words(name.replace("/", " ").replace("-", " "))) | {name.lower()}
        hit = [w for w in wanted if w in name_words or (len(w) >= 4 and w in name.lower())]
        if hit:
            results.append((len(hit) + 0.5 + bonus, "module %s  (%s; tgdocs module %s)" % (name, module["path"], name)))
        for screen_id, info in module.get("loom", {}).items():
            parts = set(re.split(r"[.\-_]", screen_id.lower()))
            for part in list(parts):
                parts.update(camel_words(part))
                parts.add(stem(part))
            hit = [w for w in wanted if w in parts or (len(w) >= 5 and any(p.startswith(w) for p in parts))]
            if hit:
                results.append((len(hit) + 0.25 + bonus, "screen %s  %s" % (screen_id, info["path"])))
        for entry in module.get("types", []):
            type_name = entry[0]
            type_words = set(camel_words(type_name))
            type_words.update(stem(w) for w in list(type_words))
            hit = [w for w in wanted if w in type_words]
            if len(hit) >= max(1, min(2, len(words))):
                results.append((len(hit) + bonus, "type %s  %s:%d" % (type_name, entry[3], entry[4])))
    results.sort(key=lambda item: (-item[0], len(item[1])))
    seen = set()
    out = []
    for score, line in results:
        if line in seen:
            continue
        seen.add(line)
        out.append(line)
        if len(out) >= limit:
            break
    return out


def declaration_lines(data, name, limit=6):
    arguments = ["-w", "-F"]
    for keyword in ("class", "struct", "enum", "protocol", "actor", "typealias", "extension", "func"):
        arguments += ["-e", "%s %s" % (keyword, name)]
    lines, more = ios_grep(data, arguments, limit=limit * 4)
    return lines[:limit], more or len(lines) > limit


def ios_type(root, data, name, modules, mac_table, by_value):
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(max_workers=2) as pool:
        declared = pool.submit(declaration_lines, data, name)
        used = pool.submit(ios_grep, data, ["-l", "-w", "-F", name], 9)
        lines, more = declared.result()
        users, more_users = used.result()
    named_files = [f for f in data["files"] if os.path.basename(f) == name + ".swift"]
    if not lines and not named_files:
        return None

    def preference(line):
        path = strip_prefix(line.split(":", 1)[0])
        text = line.split(":", 2)[-1]
        concrete = re.search(r"(class|struct|enum|actor)\s+%s\b" % re.escape(name), text) is not None
        return (os.path.basename(path) != name + ".swift", not concrete, "protocol" in text, len(path))
    lines.sort(key=preference)
    weak_declaration = not lines or preference(lines[0])[1]
    if named_files and weak_declaration:
        first = named_files[0]
        sections = [{"title": "iOS file %s.swift" % name, "lines": ["submodules/telegram-ios/" + f for f in named_files[:3]]}]
        if lines:
            sections.append({"title": "Other declarations named %s" % name, "lines": lines[:3]})
    elif lines:
        first = strip_prefix(lines[0].split(":", 1)[0])
        sections = [{"title": "iOS declaration of %s" % name, "lines": lines + (["…"] if more else [])}]
    else:
        first = named_files[0]
        sections = [{"title": "iOS file %s.swift" % name, "lines": ["submodules/telegram-ios/" + f for f in named_files[:3]]}]
    module = ios_module(first)
    siblings = [f for f in data["files"] if f.startswith(module + "/")]
    module_lines = ["submodules/telegram-ios/%s  (%d Swift files)" % (module, len(siblings))]
    if len(siblings) <= 12:
        module_lines.extend("  " + os.path.basename(f) for f in siblings)
    sections.append({"title": "iOS module", "lines": module_lines})
    strings_lines, text = file_strings(data, first, mac_table, by_value)
    hints = hints_for(text)
    if hints:
        sections.append({"title": "How it maps to macOS", "lines": hints})
    if strings_lines:
        sections.append({"title": "Strings it shows (iOS key → macOS key)", "lines": strings_lines})
    guides = nearest_guides(data, [first])
    users = [u for u in users if strip_prefix(u) != first]
    if users:
        sections.append({"title": "iOS files that use it", "lines": users + (["…"] if more_users else [])})
    if guides:
        sections.append({"title": "iOS guides to read first", "lines": guides})
    words = feature_words(name)
    counterparts = mac_counterparts(modules, words, areas=area_modules([first], feature_words(name, drop_weak=False)))
    sections.append({"title": "macOS counterparts (by name: %s)" % " ".join(expand(words)), "lines": counterparts or ["none found; try tgdocs search \"%s\"" % " ".join(words)]})
    return sections


def mac_users(root, keys, limit=6):
    from tgdocs_where import key_patterns
    if not keys:
        return []
    command = grep_command(root) + ["-c", "-F"]
    for key in keys[:40]:
        command += key_patterns(key)
    command += ["--", "*.loom", "packages/*/Strings+*.swift", "Telegram-Mac/Strings+*.swift"]
    try:
        output = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=20).stdout.decode("utf-8", "replace")
    except (OSError, subprocess.SubprocessError):
        return []
    counted = []
    for line in output.split("\n"):
        if ":" not in line:
            continue
        path, count = line.rsplit(":", 1)
        if "/Tests/" in path or not count.isdigit():
            continue
        label = "target %s (generated accessors)" % os.path.basename(path)[8:-6] if os.path.basename(path).startswith("Strings+") else "screen"
        counted.append((int(count), path, label))
    counted.sort(key=lambda item: (-item[0], item[2] != "screen", item[1]))
    return ["%s  (%d of the keys; %s)" % (path, count, label) for count, path, label in counted[:limit]]


def ios_feature(root, data, query, modules, mac_table, by_value):
    words = feature_words(query)
    sections = []
    paths = []
    if data is not None:
        keys, keyed = ios_string_search(data, query, words)
        if keys:
            lines = []
            for key in keys:
                mac = mac_keys_for(key, data["strings"], mac_table, by_value)
                lines.append('"%s" = "%s"  → macOS %s' % (key, shorten(data["strings"][key], 70), ", ".join(k for k, _ in mac[:2]) if mac else "none"))
            sections.append({"title": "iOS strings", "lines": lines})
        prefixes, counts = key_prefixes(keyed or keys, words)
        family = [k for k in (keyed or keys) if any(k.startswith(p + ".") for p in prefixes[:2])][:30]
        family += [k for k in keys if k not in family]
        mapped = []
        for key in family:
            for mac_key, why in mac_keys_for(key, data["strings"], mac_table, by_value)[:1]:
                distinctive = why.startswith("same key") or len(data["strings"][key].split()) >= 2
                if distinctive and mac_key not in mapped:
                    mapped.append(mac_key)
        mac_files = mac_users(root, mapped)
        if mac_files:
            sections.append({"title": "macOS files that show the same keys (%d of %d iOS keys exist on macOS)" % (len(mapped), len(family)), "lines": mac_files})
        used = []
        for prefix in prefixes[:2]:
            for count, path in files_using_prefix(data, prefix):
                if path not in [u[1] for u in used]:
                    used.append((count, path, prefix))
        if used:
            used.sort(key=lambda item: -item[0])
            sections.append({"title": "iOS files that show these strings (by uses of %s)" % ", ".join(p + ".*" for p in prefixes[:2]),
                             "lines": ["submodules/telegram-ios/%s  (%d)" % (path, count) for count, path, _ in used[:6]]})
            paths.extend(path for _, path, _ in used[:6])
        elif keys:
            uses, more = ios_grep(data, ["-w", "-F", accessor_name(keys[0])], limit=6)
            if uses:
                sections.append({"title": "iOS uses of %s" % keys[0], "lines": uses + (["…"] if more else [])})
                paths.extend(strip_prefix(u.split(":", 1)[0]) for u in uses)
        named = score_paths(data, words)
        if named:
            sections.append({"title": "iOS files (by name)", "lines": ["submodules/telegram-ios/" + p + ("  (shared with macOS: call it, do not port it)" if p.startswith(("submodules/TelegramCore/", "submodules/Postbox/", "submodules/SSignalKit/", "submodules/TelegramApi/", "submodules/MTProtoRustEngine/")) else "") for p in named]})
            paths.extend(p for p in named if p not in paths)
        guides = nearest_guides(data, paths)
        topical = [g for g in data["guides"] if any(w in g.lower() for w in words if len(w) >= 4)]
        guides += ["submodules/telegram-ios/" + g for g in topical[:3] if "submodules/telegram-ios/" + g not in guides]
        if guides:
            sections.append({"title": "iOS guides to read first", "lines": guides[:4]})
    counterparts = mac_counterparts(modules, words, areas=area_modules(paths, words))
    if counterparts:
        sections.append({"title": "macOS counterparts (by name: %s)" % " ".join(expand(words)), "lines": counterparts})
    return sections


def missing_note(root):
    return {"title": "telegram-ios is not checked out", "lines": [
        "iOS results need the sources: git submodule update --init --reference <main checkout>/.git/modules/submodules/telegram-ios -- submodules/telegram-ios",
        "or link a pinned copy with agent-scratch/link-pins.sh <worktree> (never commit the link), or point TGDOCS_IOS at any telegram-ios checkout.",
        "The macOS half below still works."]}


def ios(root, query, modules, cache=True):
    import tgdocs_where as tw
    query = query.strip().strip("\"'").strip()
    if not query:
        return {"query": query, "found": False, "kinds": [], "ios_root": None, "sections": []}
    data = load(root, cache)
    mac_table = tw.strings_table(root)
    by_value = mac_index(mac_table)
    sections = []
    kinds = []
    if data is None:
        sections.append(missing_note(root))
    else:
        note = "telegram-ios %s at %s" % (data["source"], data["head"][:10])
        if data["source"] != "submodule":
            pinned = pinned_sha(root)
            if pinned and not data["head"].startswith(pinned[:10]):
                note += " (this tree pins %s; line numbers may differ)" % pinned[:10]
        sections.append({"title": "Source", "lines": [note, "Porting guide: docs/PORTING_FROM_IOS.md (tgdocs show PORTING_FROM_IOS)"]})
    stripped = ACCESSOR_PREFIX.sub("", query)
    single = re.match(r"^[A-Za-z][A-Za-z0-9_.\-]*$", stripped) is not None
    if data is not None and single:
        key = accessor_key(data["strings"], stripped)
        if key is not None and (key in data["strings"]):
            found, use_paths = ios_key_section(data, key, mac_table, by_value)
            sections += found
            context = set()
            for path in use_paths[:4]:
                context.update(camel_words(os.path.basename(path).split(".")[0]))
            mac = mac_keys_for(key, data["strings"], mac_table, by_value, context)
            sections += mac_key_sections(root, mac, mac_table) or [{"title": "macOS string", "lines": [
                'none. Add "%s" = "%s"; to Telegram-Mac/en.lproj/Localizable.strings (UTF-16; tgdocs how "add a string")%s' % (
                    IOS_PLURAL.match(key).group(1) + "_one/_other" if IOS_PLURAL.match(key) else key, shorten(data["strings"][key], 80),
                    "; plurals become _one and _other" if IOS_PLURAL.match(key) else "")]}]
            guides = nearest_guides(data, use_paths)
            if guides:
                sections.append({"title": "iOS guides to read first", "lines": guides})
            kinds.append("ios string")
    if not kinds and single and stripped in mac_table:
        mac_value = mac_table[stripped]
        sections += mac_key_sections(root, [(stripped, "macOS key")], mac_table)
        if data is not None:
            normalized = normalize_value(mac_value)
            match = MAC_PLURAL.match(stripped)
            candidates = [k for k, v in data["strings"].items() if normalize_value(v) == normalized]
            if match:
                candidates += [k for k in data["strings"] if IOS_PLURAL.match(k) and IOS_PLURAL.match(k).group(1) == match.group(1)]
            if stripped in data["strings"]:
                candidates.insert(0, stripped)
            unique = []
            for key in candidates:
                if accessor_name(key) not in [accessor_name(k) for k in unique]:
                    unique.append(key)
            for key in unique[:2]:
                found, _ = ios_key_section(data, key, mac_table, by_value)
                sections += found
            if not unique:
                sections.append({"title": "iOS string", "lines": ["no iOS key with this text"]})
        kinds.append("macos string")
    if not kinds and data is not None and IDENTIFIER.match(stripped) and len(stripped) > 3:
        found = ios_type(root, data, stripped, modules, mac_table, by_value)
        if found:
            sections += found
            kinds.append("ios type")
    if not kinds:
        found = ios_feature(root, data, query, modules, mac_table, by_value)
        if data is None:
            values = [k for k, v in mac_table.items() if v.lower() == query.lower()]
            if values:
                found = mac_key_sections(root, [(values[0], "same text")], mac_table) + found
        if found:
            sections += found
            kinds.append("feature")
    real = [s for s in sections if s["title"] not in ("Source", "telegram-ios is not checked out")]
    return {"query": query, "found": bool(real), "kinds": kinds, "ios_root": data["ios"] if data else None, "sections": sections}
