import bisect
import marshal
import math
import os
import re
import sys
from array import array

sys.dont_write_bytecode = True

INDEX_VERSION = 18
PAGE_BYTES = 8000
DEFAULT_BUDGET = 3500
HOW_DOC = "docs/HOW_TO.md"

USAGE = """tgdocs: offline search over Telegram for macOS docs, modules and code.

  tgdocs search "<words>" [--limit N] [--budget BYTES]   ranked doc sections, module cards, recipes
  tgdocs show <id|path[:line]> [page]                    one section, 8 KB pages
  tgdocs how "<task>"                                     the recipe for a task (add a screen, fix a crash, ...)
  tgdocs module <Name>                                    module card for a package, target, XPC service or lab
  tgdocs modules [--hubs] [filter]                        every module with its purpose (or by dependents)
  tgdocs where "<thing>"                                  code behind a UI string, key, screen id, library
                                                          function, hook, type or function
  tgdocs ios "<feature, string key or iOS type>"          the telegram-ios code and strings behind a feature and
                                                          their macOS counterparts (keys, screens, modules)
  tgdocs lint                                             stale paths, links and repo names in the docs
  tgdocs reindex                                          rebuild the cached index now

Every command takes --json. The index is cached in .build/tgdocs and rebuilt when sources change.
Run from anywhere inside the repository."""


def find_root():
    probe = os.getcwd()
    while True:
        if os.path.isdir(os.path.join(probe, "Telegram-Mac")) and os.path.isfile(os.path.join(probe, "AGENTS.md")):
            return probe
        parent = os.path.dirname(probe)
        if parent == probe:
            break
        probe = parent
    here = os.path.dirname(os.path.realpath(__file__))
    return os.path.dirname(os.path.dirname(here))


ROOT = find_root()
CACHE_DIR = os.path.join(ROOT, ".build", "tgdocs")


def rel(path, base=None):
    return os.path.relpath(path, base or ROOT).replace(os.sep, "/")


def read_text(path):
    try:
        with open(path, "rb") as handle:
            data = handle.read()
    except OSError:
        return None
    if data[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return data.decode("utf-16", "replace")
    return data.decode("utf-8-sig", "replace")


def mtime(path):
    try:
        return os.stat(path).st_mtime_ns
    except OSError:
        return 0


STOP = set("""a an the to of in on at for and or is are be been do does did how i my me we you it its this that these those
what which where when who why with from by as can should would could into about there here get got make use using used want need
via per not no yes if then than so just any some all each every one our your their them they has have had was were will shall
please find show tell give way new please""".split())

SYNONYMS = {
    "toggle": ["switch", "switchrow"],
    "switch": ["toggle"],
    "setting": ["settings", "preference"],
    "preference": ["settings"],
    "crash": ["crashes", "symbolicate", "dsym"],
    "symbolicate": ["dsym", "symbolication", "crash"],
    "string": ["localizable", "l10n"],
    "localize": ["localizable", "l10n", "string"],
    "translation": ["l10n", "localizable"],
    "screen": ["loom", "document"],
    "modal": ["sheet"],
    "test": ["tests", "flowtests"],
    "perf": ["performance"],
    "performance": ["perf"],
    "slow": ["performance"],
    "scroll": ["scrolling", "listbench"],
    "leak": ["leaks", "memory"],
    "memory": ["footprint"],
    "permission": ["permissions", "grant"],
    "plugin": ["plugins", "addon"],
    "addon": ["plugin"],
    "api": ["telegram", "telegramengine"],
    "xpc": ["service", "untrusted"],
    "parse": ["xpc", "untrusted"],
    "parser": ["xpc", "untrusted"],
    "land": ["landing", "push"],
    "push": ["landing"],
    "commit": ["landing"],
    "icon": ["image", "icons"],
    "row": ["rows"],
    "draw": ["drawn", "render"],
    "drawn": ["draw"],
    "bubble": ["bubbles", "message"],
    "beta": ["shipping"],
    "release": ["shipping"],
    "dictator": ["harness", "agent"],
    "harness": ["dictator"],
    "hook": ["hooks", "appaction"],
    "navigate": ["navigation", "open"],
    "analytics": ["events"],
    "wallet": ["ton"],
    "profile": ["profiling", "xctrace", "instruments"],
}

TOKEN_RE = re.compile(r"[A-Za-z][A-Za-z0-9]*|[0-9]+")
DOTTED_RE = re.compile(r"[A-Za-z][A-Za-z0-9_]*(?:[.\-][A-Za-z0-9_]+)+")
CAMEL_RE = re.compile(r"[A-Z]+(?=[A-Z][a-z])|[A-Z]?[a-z]+|[A-Z]+|[0-9]+")


def stem(word):
    if len(word) > 4 and word.endswith("ies"):
        return word[:-3] + "y"
    if len(word) > 3 and word.endswith("s") and not word.endswith(("ss", "us", "is")):
        word = word[:-1]
    if len(word) > 6 and word.endswith("ing"):
        return word[:-3]
    if len(word) > 5 and word.endswith("ed") and not word.endswith("eed"):
        return word[:-2]
    if len(word) > 3 and word.endswith(("che", "she", "sse", "xe", "zze")):
        return word[:-1]
    return word


STOP_STEMS = STOP | {stem(word) for word in STOP}
STEM_SYNONYMS = {stem(word): synonyms for word, synonyms in SYNONYMS.items()}


def tokenize(text, out=None):
    if out is None:
        out = []
    append = out.append
    for raw in TOKEN_RE.findall(text):
        low = raw.lower()
        append(stem(low))
        if not raw.islower() and not raw.isupper() and len(raw) > 3:
            parts = CAMEL_RE.findall(raw)
            if len(parts) > 1:
                for part in parts:
                    append(stem(part.lower()))
    for raw in DOTTED_RE.findall(text):
        append(raw.lower())
    return out


def query_terms(query):
    words = tokenize(query)
    terms = []
    seen = set()
    for word in words:
        if word in STOP_STEMS or word in seen:
            continue
        seen.add(word)
        terms.append((word, 1.0))
    expanded = []
    plain = [w for w in re.findall(r"[a-z0-9]+", query.lower()) if w not in STOP]
    for first, second in zip(plain, plain[1:]):
        compound = first + second
        if compound not in seen:
            seen.add(compound)
            expanded.append((compound, 0.8))
    for word, _ in terms:
        for synonym in STEM_SYNONYMS.get(word, []):
            synonym = stem(synonym)
            if synonym not in seen:
                seen.add(synonym)
                expanded.append((synonym, 0.35))
    return terms, expanded


def github_slug(heading):
    text = re.sub(r"`|\*|_(?=\W)|(?<=\W)_", "", heading)
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = text.strip().lower()
    text = re.sub(r"[^\w\- ]", "", text)
    return text.replace(" ", "-")


HEADING_RE = re.compile(r"^(#{1,6})[ \t]+(.+?)[ \t#]*$")


def next_fence(line, fence):
    stripped = line.lstrip()
    if fence:
        if stripped.startswith(fence) and not stripped.rstrip().strip(fence[0]):
            return ""
        return fence
    marker = re.match(r"`{3,}|~{3,}", stripped)
    return marker.group() if marker else ""


def page_split_with_lines(text, limit=PAGE_BYTES):
    if len(text.encode("utf-8")) <= limit:
        return [(text, 0)]
    pages = []
    current = []
    size = 0
    current_line = None
    fence = ""
    paragraph = []
    paragraph_line = 0
    psize = 0

    def leading_blank(lines):
        count = 0
        for line in lines:
            if line.strip():
                break
            count += 1
        return count

    def flush_current():
        nonlocal current, size, current_line
        if current:
            page = "\n".join(current).strip("\n")
            if page:
                pages.append((page, (current_line or 0) + leading_blank(current)))
        current = []
        size = 0
        current_line = None

    def flush_paragraph():
        nonlocal current, size, paragraph, psize, current_line
        if size + psize > limit and current:
            flush_current()
        if psize > limit:
            for offset, line in enumerate(paragraph):
                line_number = paragraph_line + offset
                encoded = line.encode("utf-8")
                if size + len(encoded) + 1 > limit and current:
                    flush_current()
                start = 0
                while len(encoded) - start > limit:
                    chunk = encoded[start:start + limit].decode("utf-8", "ignore")
                    if not chunk:
                        raise ValueError("Page limit is too small for a UTF-8 character")
                    pages.append((chunk, line_number))
                    start += len(chunk.encode("utf-8"))
                current.append(encoded[start:].decode("utf-8") if start else line)
                if current_line is None:
                    current_line = line_number
                size += len(encoded) - start + 1
        else:
            if paragraph:
                if current_line is None and not current:
                    current_line = paragraph_line
                current.extend(paragraph)
                size += psize
        paragraph = []
        psize = 0

    for line_number, line in enumerate(text.split("\n")):
        fence = next_fence(line, fence)
        if not paragraph:
            paragraph_line = line_number
        paragraph.append(line)
        psize += len(line.encode("utf-8")) + 1
        if not fence and not line.strip():
            flush_paragraph()
    flush_paragraph()
    flush_current()
    return pages or [(text[:limit], 0)]


def page_split(text, limit=PAGE_BYTES):
    return [page for page, _ in page_split_with_lines(text, limit)]


def markdown_sections(text, base_id, path, kind, prior, topic=None):
    lines = text.split("\n")
    fence = ""
    doc_title = topic
    blocks = []
    current = {"heading": "", "level": 1, "line": 1, "lines": [], "trail": []}
    trail = {}
    for number, line in enumerate(lines, 1):
        fence = next_fence(line, fence)
        if not fence:
            match = HEADING_RE.match(line)
            if match:
                level = len(match.group(1))
                heading = match.group(2).strip()
                if level == 1 and not blocks and not current["heading"]:
                    if doc_title is None or topic is None:
                        doc_title = re.sub(r"`", "", heading)
                    current["lines"].append(line)
                    continue
                if 2 <= level <= 3:
                    blocks.append(current)
                    trail[level] = heading
                    for deeper in range(level + 1, 7):
                        trail.pop(deeper, None)
                    parents = [trail[k] for k in sorted(trail) if k < level]
                    current = {"heading": heading, "level": level, "line": number, "lines": [line], "trail": parents}
                    continue
        current["lines"].append(line)
    blocks.append(current)
    if doc_title is None:
        doc_title = os.path.basename(path)
    out = []
    used = {}
    for block in blocks:
        body = "\n".join(block["lines"]).strip("\n")
        if not body.strip():
            continue
        if block["heading"] and not any(line.strip() for line in block["lines"][1:]):
            continue
        if block["heading"]:
            base_slug = slug = github_slug(block["heading"]) or "section"
            while slug in used:
                used[base_slug] += 1
                slug = "%s-%d" % (base_slug, used[base_slug])
            used[slug] = 0
            section_id = base_id + "/" + slug
            crumbs = [doc_title] + [re.sub(r"`", "", t) for t in block["trail"]] + [re.sub(r"`", "", block["heading"])]
            title = " › ".join(crumbs)
        else:
            section_id = base_id
            title = doc_title
        raw = "\n".join(block["lines"])
        leading = len(raw) - len(raw.lstrip("\n"))
        pages = page_split_with_lines(body)
        for number, (page, start_line) in enumerate(pages, 1):
            out.append({
                "id": section_id if number == 1 else "%s~%d" % (section_id, number),
                "title": title if number == 1 else "%s (%d)" % (title, number),
                "path": path,
                "line": block["line"] + leading + start_line,
                "kind": kind,
                "prior": prior,
                "text": page,
                "keys": "",
            })
    return out


def doc_sources(watch_dirs=None):
    sources = []
    if watch_dirs is None:
        watch_dirs = set()

    def add_tree(base, prefix, kind, prior, exclude=()):
        top = os.path.join(ROOT, base)
        watch_dirs.add(base)
        if not os.path.isdir(top):
            return
        for directory, dirs, files in os.walk(top):
            watch_dirs.add(rel(directory))
            dirs[:] = sorted(d for d in dirs if not d.startswith(".") and d not in ("screenshots", "img", "fixtures", "generated"))
            for name in sorted(files):
                if not name.endswith(".md"):
                    continue
                full = os.path.join(directory, name)
                path = rel(full)
                if path in exclude:
                    continue
                inner = rel(full, top)[:-3]
                if base == "packages/Loom/docs" and inner == "README":
                    inner = "docs/README"
                sources.append((path, prefix + inner, kind, prior))

    for name, prior in (("AGENTS.md", 1.0), ("INSTALL.md", 0.8), ("CONTRIBUTING.md", 0.75), ("XCODE27.md", 0.8)):
        if os.path.isfile(os.path.join(ROOT, name)):
            sources.append((name, name[:-3], "guide", prior))
    add_tree("docs", "", "guide", 1.0)
    add_tree("packages/Loom/Sources/LoomCompiler/Docs", "lang/", "language", 0.95)
    add_tree("packages/Loom/docs", "loom-repo/", "engine", 0.7)
    for path, doc_id in (("packages/Loom/README.md", "loom-repo/README"),
                         ("packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md", "prelude"),
                         ("packages/LoomTelegram/Sources/LoomTelegram/Resources/design.md", "design"),
                         ("mockups/README.md", "mockups/README")):
        if os.path.isfile(os.path.join(ROOT, path)):
            sources.append((path, doc_id, "language" if doc_id in ("prelude", "design") else "guide", 0.9))
    packages = os.path.join(ROOT, "packages")
    for name in sorted(os.listdir(packages)):
        if name == "Loom":
            continue
        package = os.path.join(packages, name)
        readme = os.path.join(package, "README.md")
        if os.path.isfile(readme):
            sources.append((rel(readme), "packages/%s/README" % name, "readme", 1.0))
    tools = os.path.join(ROOT, "tools")
    for directory, dirs, files in os.walk(tools):
        watch_dirs.add(rel(directory))
        depth = os.path.relpath(directory, tools).count(os.sep)
        dirs[:] = sorted(d for d in dirs if not d.startswith(".") and d not in ("agent-harness", "Sources", "Fixtures", "fixtures", "node_modules") and depth < 2)
        if "README.md" in files:
            path = rel(os.path.join(directory, "README.md"))
            sources.append((path, path[:-3], "readme", 0.7))
    harness = os.path.join(ROOT, "tools/agent-harness")
    for name in ("README.md", "CONTRIBUTING.md"):
        if os.path.isfile(os.path.join(harness, name)):
            sources.append(("tools/agent-harness/" + name, "dictator/" + name[:-3], "dictator", 0.8))
    add_tree("tools/agent-harness/docs", "dictator/", "dictator", 0.8)
    return sources


def watched_dirs():
    dirs = ["docs", "packages", "tools", "packages/Loom/Sources/LoomCompiler/Docs", "packages/Loom/docs",
            "tools/agent-harness/docs", "Telegram-Mac", "Telegram-Mac/packages-integration/hooks"]
    return set(dirs)


def section_terms(section):
    weights = {}
    for term in tokenize(section["text"]):
        weights[term] = weights.get(term, 0) + 1
    for term in tokenize(section["title"]):
        weights[term] = weights.get(term, 0) + 4
    for term in tokenize(section["keys"]):
        weights[term] = weights.get(term, 0) + 3
    for term in tokenize(section["id"].replace("/", " ")):
        weights[term] = weights.get(term, 0) + 2
    return weights


def build_postings(sections):
    postings = {}
    lengths = array("f")
    for index, section in enumerate(sections):
        weights = section_terms(section)
        lengths.append(float(sum(weights.values())))
        for term, weight in weights.items():
            entry = postings.get(term)
            if entry is None:
                entry = postings[term] = (array("I"), array("H"))
            entry[0].append(index)
            entry[1].append(min(weight, 65535))
    terms = sorted(postings)
    offsets = array("I")
    all_ids = array("I")
    all_weights = array("H")
    for term in terms:
        offsets.append(len(all_ids))
        all_ids.extend(postings[term][0])
        all_weights.extend(postings[term][1])
    offsets.append(len(all_ids))
    packed = {"terms": "\n".join(terms), "offsets": offsets.tobytes(), "ids": all_ids.tobytes(), "weights": all_weights.tobytes()}
    return packed, lengths.tobytes()


class Index:
    def __init__(self, data):
        self.data = data
        self.sections = data["sections"]
        postings = data["postings"]
        self.terms = postings["terms"].split("\n")
        self.offsets = array("I")
        self.offsets.frombytes(postings["offsets"])
        self.ids = memoryview(postings["ids"])
        self.weights = memoryview(postings["weights"])
        self.lengths = array("f")
        self.lengths.frombytes(data["lengths"])
        self.average = (sum(self.lengths) / len(self.lengths)) if self.lengths else 1.0
        self.by_id = None

    def posting(self, term):
        position = bisect.bisect_left(self.terms, term)
        if position >= len(self.terms) or self.terms[position] != term:
            return None
        start, end = self.offsets[position], self.offsets[position + 1]
        ids = array("I")
        ids.frombytes(self.ids[start * 4:end * 4])
        weights = array("H")
        weights.frombytes(self.weights[start * 2:end * 2])
        return ids, weights

    def section(self, section_id):
        if self.by_id is None:
            self.by_id = {s[0]: i for i, s in enumerate(self.sections)}
        return self.by_id.get(section_id)


SECTION_FIELDS = ("id", "title", "path", "line", "kind", "prior", "text", "keys")


def pack_section(section):
    return tuple(section[field] for field in SECTION_FIELDS)


def signature(files, dirs):
    return [(path, mtime(os.path.join(ROOT, path))) for path in files] + [(path + "/", mtime(os.path.join(ROOT, path))) for path in dirs]


def signature_fresh(stored):
    for path, stamp in stored:
        if mtime(os.path.join(ROOT, path.rstrip("/"))) != stamp:
            return False
    return True


def load_cache(name):
    path = os.path.join(CACHE_DIR, name)
    try:
        with open(path, "rb") as handle:
            data = marshal.load(handle)
    except (OSError, EOFError, ValueError, TypeError):
        return None
    if not isinstance(data, dict) or data.get("version") != INDEX_VERSION or data.get("root") != ROOT:
        return None
    return data


class CacheWriteError(Exception):
    pass


def save_cache(name, data):
    path = os.path.join(CACHE_DIR, name)
    temporary = "%s.%d.tmp" % (path, os.getpid())
    try:
        os.makedirs(CACHE_DIR, exist_ok=True)
        with open(temporary, "wb") as handle:
            marshal.dump(data, handle)
        os.replace(temporary, path)
    except OSError as error:
        try:
            os.unlink(temporary)
        except OSError:
            pass
        raise CacheWriteError("%s: cannot write the cache (%s)" % (rel(path), error.strerror)) from error


_modules_cache = None


def modules_data(force=False):
    global _modules_cache
    if _modules_cache is not None and not force:
        return _modules_cache
    import tgdocs_modules as tm
    cached = None if force else load_cache("modules.marshal")
    if cached is not None and signature_fresh(cached["signature"]):
        _modules_cache = cached
        return cached
    data = tm.scan_all(ROOT)
    data["version"] = INDEX_VERSION
    data["root"] = ROOT
    data["signature"] = signature(data.pop("watch_files"), data.pop("watch_dirs"))
    save_cache("modules.marshal", data)
    _modules_cache = data
    return data


def disambiguate_section_ids(sections):
    reserved = {section["id"] for section in sections}
    if len(reserved) == len(sections):
        return
    groups = []
    for section in sections:
        if groups:
            pages = groups[-1]
            first = pages[0]
            if section["path"] == first["path"] and section["id"] == "%s~%d" % (first["id"], len(pages) + 1):
                pages.append(section)
                continue
        groups.append([section])

    claimed = set()
    for pages in sorted(reversed(groups), key=lambda group: group[0]["id"]):
        ids = [page["id"] for page in pages]
        if claimed.intersection(ids):
            base = ids[0]
            suffix = 1
            while True:
                candidate = "%s-%d" % (base, suffix)
                ids = [candidate] + ["%s~%d" % (candidate, n) for n in range(2, len(pages) + 1)]
                if reserved.isdisjoint(ids):
                    break
                suffix += 1
            for page, page_id in zip(pages, ids):
                page["id"] = page_id
            reserved.update(ids)
        claimed.update(ids)


def build_index():
    import tgdocs_modules as tm
    sections = []
    files = []
    dirs = watched_dirs()
    for path, base_id, kind, prior in doc_sources(dirs):
        text = read_text(os.path.join(ROOT, path))
        if text is None:
            continue
        files.append(path)
        if path == HOW_DOC:
            for section in markdown_sections(text, "how", path, "recipe", 1.25):
                if section["id"] == "how":
                    section["prior"] = 0.6
                sections.append(section)
            continue
        if path == "docs/START_HERE.md":
            prior = 1.1
        sections.extend(markdown_sections(text, base_id, path, kind, prior))
    modules = modules_data()
    for card in tm.module_sections(modules):
        sections.append(card)
    libraries_path = tm.LIBRARIES_PATH
    for section in tm.library_sections(ROOT, libraries_path, modules):
        sections.append(section)
    files.append(libraries_path)
    disambiguate_section_ids(sections)
    postings, lengths = build_postings(sections)
    data = {
        "version": INDEX_VERSION,
        "root": ROOT,
        "signature": signature(files, sorted(dirs)) + modules["signature"],
        "sections": [pack_section(s) for s in sections],
        "postings": postings,
        "lengths": lengths,
    }
    save_cache("index.marshal", data)
    return data


_index = None


def load_index(force=False):
    global _index
    if _index is not None and not force:
        return _index
    data = None if force else load_cache("index.marshal")
    if data is None or not signature_fresh(data["signature"]):
        data = build_index()
    _index = Index(data)
    return _index


def score_sections(index, query, kinds=None, limit=8):
    terms, expanded = query_terms(query)
    if not terms:
        return [], terms
    total_sections = len(index.sections)
    scores = {}
    matched = {}
    term_idf = {}
    k1 = 1.2
    b = 0.55
    for term, boost in terms + expanded:
        posting = index.posting(term)
        if posting is None:
            continue
        ids, weights = posting
        frequency = len(ids)
        idf = math.log(1 + (total_sections - frequency + 0.5) / (frequency + 0.5))
        term_idf[term] = idf
        average = index.average
        lengths = index.lengths
        for position in range(frequency):
            doc = ids[position]
            tf = weights[position]
            norm = tf * (k1 + 1) / (tf + k1 * (1 - b + b * lengths[doc] / average))
            scores[doc] = scores.get(doc, 0.0) + boost * idf * norm
            if boost == 1.0:
                matched.setdefault(doc, set()).add(term)
    if not scores:
        return [], terms
    total_weight = sum(term_idf.get(term, 0.0) for term, _ in terms) or 1.0
    eligible = scores.items()
    if kinds:
        eligible = ((doc, score) for doc, score in scores.items() if index.sections[doc][4] in kinds)
    candidates = sorted(eligible, key=lambda item: -item[1])[:400]
    lowered_query = " ".join(word for word in re.findall(r"[a-z0-9.]+", query.lower()) if word not in STOP)
    plain_terms = [term for term, _ in terms]
    compounds = set(term for term, boost in expanded if boost == 0.8)
    wants_module = bool(set(re.findall(r"[a-z]+", query.lower())) & {"package", "packages", "module", "modules", "owns", "target"})
    ranked = []
    for doc, score in candidates:
        section = index.sections[doc]
        coverage = sum(term_idf.get(term, 0.0) for term in matched.get(doc, ())) / total_weight
        score *= 0.25 + 0.75 * coverage * coverage
        title_terms = set(tokenize(section[1].split(" › ")[-1] + " " + section[0].rsplit("/", 1)[-1]))
        in_title = sum(1 for term in plain_terms if term in title_terms)
        score *= 1 + 0.5 * in_title / len(plain_terms)
        if lowered_query and len(lowered_query) > 3 and lowered_query in section[1].lower():
            score *= 1.4
        if section[4] == "module":
            if wants_module:
                score *= 1.6
            name = section[0][7:].lower()
            if name in plain_terms or name in lowered_query.split() or name in compounds:
                score *= 2.5 if len(plain_terms) <= 3 else 1.4
        score *= section[5]
        ranked.append((score, doc))
    ranked.sort(key=lambda item: -item[0])
    out = []
    per_path = {}
    for score, doc in ranked:
        path = index.sections[doc][2]
        if per_path.get(path, 0) >= 2 and index.sections[doc][4] not in ("module", "library"):
            continue
        per_path[path] = per_path.get(path, 0) + 1
        out.append((score, doc))
        if len(out) >= limit:
            break
    return out, terms


MD_CLEAN = re.compile(r"\[([^\]]*)\]\([^)]*\)|[*`|>]+|^#+\s*|^\s*[-*]\s+")


def excerpt(text, terms, width=170):
    best = ""
    best_score = -1
    wanted = set(term for term, _ in terms)
    fence = ""
    for line in text.split("\n"):
        stripped = line.strip()
        fence = next_fence(line, fence)
        if stripped.startswith(("```", "~~~")):
            continue
        if not stripped or stripped.startswith("#") or set(stripped) <= set("|-: "):
            continue
        line_terms = set(tokenize(stripped))
        score = len(wanted & line_terms) * 3 - (1 if fence else 0)
        if score > best_score:
            best_score = score
            best = stripped
    best = MD_CLEAN.sub(lambda m: m.group(1) if m.group(1) is not None else " ", best)
    best = re.sub(r"\s+", " ", best).strip()
    if len(best) > width:
        best = best[: width - 1].rstrip() + "…"
    return best


def clip(text, budget):
    encoded = text.encode("utf-8")
    if len(encoded) <= budget:
        return text, False
    cut = encoded[:budget].decode("utf-8", "ignore")
    newline = cut.rfind("\n")
    if newline > budget * 0.6:
        cut = cut[:newline]
    return cut, True


def emit_json(value):
    import json
    sys.stdout.write(json.dumps(value, ensure_ascii=False, indent=1) + "\n")


def hit_record(index, doc, score, terms):
    section = index.sections[doc]
    return {"id": section[0], "title": section[1], "path": section[2], "line": section[3], "kind": section[4],
            "score": round(score, 2), "excerpt": excerpt(section[6], terms)}


def command_search(args, as_json, kinds=None, label="search"):
    limit = 8
    budget = DEFAULT_BUDGET
    words = []
    iterator = iter(args)
    for arg in iterator:
        if arg not in ("--limit", "--budget"):
            words.append(arg)
            continue
        minimum = 1 if arg == "--limit" else 0
        try:
            value = int(next(iterator, ""))
        except ValueError:
            value = -1
        if value < minimum:
            sys.stderr.write("tgdocs %s: %s requires an integer >= %d\n" % (label, arg, minimum))
            return 2
        if arg == "--limit":
            limit = value
        else:
            budget = value
    query = " ".join(words).strip()
    if not query:
        sys.stderr.write("usage: tgdocs %s \"<words>\"\n" % label)
        return 2
    index = load_index()
    hits, terms = score_sections(index, query, kinds=kinds, limit=limit)
    records = [hit_record(index, doc, score, terms) for score, doc in hits]
    top_text = ""
    if hits:
        top = index.sections[hits[0][1]]
        top_text, clipped = clip(top[6], budget)
        if clipped:
            top_text += "\n… (clipped; tgdocs show %s)" % top[0]
    if as_json:
        emit_json({"query": query, "hits": records, "top": {"id": records[0]["id"], "text": top_text} if records else None})
        return 0 if records else 1
    if not records:
        print("No matches for %r. Try other words, `tgdocs where %s`, or `tgdocs modules`." % (query, query))
        return 1
    for number, record in enumerate(records, 1):
        print("%d. %s  [%s]  %s:%d" % (number, record["id"], record["kind"], record["path"], record["line"]))
        print("   %s" % record["title"])
        if record["excerpt"]:
            print("   %s" % record["excerpt"])
    top = records[0]
    print("\n──── %s (%s:%d) ────" % (top["id"], top["path"], top["line"]))
    print(top_text)
    print("\nMore: tgdocs show <id> [page]")
    return 0


def resolve_show(index, target):
    target = target.replace(os.sep, "/")
    if index.section(target) is not None:
        return index.section(target)
    lowered = target.lower().rstrip("/")
    if lowered.endswith(".md"):
        lowered = lowered[:-3]
    line = None
    match = re.match(r"^(.*?):(\d+)$", target)
    if match and len(match.group(2)) <= 9:
        target_path, line = match.group(1), int(match.group(2))
        paths = show_path_candidates(target_path)
        best = None
        for number, section in enumerate(index.sections):
            if section[2] not in paths or section[3] > line:
                continue
            if section[3] == line:
                return number
            if best is None or section[3] >= index.sections[best][3]:
                best = number
        if best is not None:
            return best
    paths = show_path_candidates(target)
    for number, section in enumerate(index.sections):
        if section[2] in paths or section[0].lower() == lowered:
            return number
    for number, section in enumerate(index.sections):
        if section[0].lower() == "docs/" + lowered or section[0].lower() == lowered.replace("docs/", "", 1):
            return number
    candidates = [n for n, s in enumerate(index.sections) if s[0].lower().endswith("/" + lowered) or s[0].lower().startswith(lowered)]
    if len(candidates) >= 1:
        return candidates[0]
    return None


def show_path_candidates(path):
    try:
        relative = os.path.relpath(os.path.join(ROOT, path), ROOT)
    except ValueError:
        return (path,)
    candidates = (path, relative, relative.replace(os.sep, "/"))
    if os.name == "nt" and relative.lower().endswith(".md") and not relative.startswith(".." + os.sep):
        try:
            canonical = os.path.realpath(os.path.join(ROOT, relative), strict=True)
            return candidates + (rel(canonical),)
        except (OSError, ValueError):
            pass
    return candidates


def command_show(args, as_json):
    if not args:
        sys.stderr.write("usage: tgdocs show <id|path[:line]> [page]\n")
        return 2
    target = args[0]
    line_match = re.match(r"^(.*?):(\d+)$", target)
    if line_match and len(line_match.group(2)) > 9:
        sys.stderr.write("tgdocs show: line requires a reasonable decimal integer\n")
        return 2
    page = None
    if len(args) > 1:
        try:
            page = int(args[1]) if args[1].isdecimal() and len(args[1]) <= 6 else 0
        except ValueError:
            page = 0
        if page < 1:
            sys.stderr.write("tgdocs show: page requires a positive decimal integer\n")
            return 2
    index = load_index()
    if target.startswith("module/"):
        return command_module([target[7:]], as_json)
    found = resolve_show(index, target)
    if found is None:
        hits, _ = score_sections(index, target.replace("/", " ").replace("-", " "), limit=5)
        sys.stderr.write("Unknown id %r.%s\n" % (target, (" Closest: " + ", ".join(index.sections[d][0] for _, d in hits)) if hits else ""))
        return 1
    section = index.sections[found]
    base = section[0]
    current = 1
    stem, _, suffix = base.rpartition("~")
    if suffix.isdecimal():
        first = index.section(stem)
        if first is not None and index.sections[first][2] == section[2]:
            base, current = stem, int(suffix)

    def page_index(number):
        position = index.section("%s~%d" % (base, number))
        if position is not None and index.sections[position][2] == section[2]:
            return position
        return None

    if page == 1 and current > 1:
        first = index.section(base)
        if first is not None and index.sections[first][2] == section[2]:
            section = index.sections[first]
            current = 1
    elif page is not None and page > 1:
        paged = page_index(page)
        if paged is None:
            sys.stderr.write("%s has no page %d\n" % (base, page))
            return 1
        section = index.sections[paged]
        current = page
    next_page = page_index(current + 1)
    if as_json:
        emit_json({"id": section[0], "title": section[1], "path": section[2], "line": section[3], "text": section[6],
                   "next": index.sections[next_page][0] if next_page is not None else None})
        return 0
    print("# %s\n%s:%d\n" % (section[1], section[2], section[3]))
    print(section[6])
    if next_page is not None:
        print("\n… continued: tgdocs show %s" % index.sections[next_page][0])
    return 0


def command_how(args, as_json):
    query = " ".join(a for a in args if not a.startswith("--")).strip()
    if not query:
        index = load_index()
        recipes = [s for s in index.sections if s[4] == "recipe" and s[0] != "how" and "~" not in s[0]]
        if as_json:
            emit_json({"recipes": [{"id": s[0], "title": s[1].split(" › ")[-1]} for s in recipes]})
            return 0
        print("Recipes (tgdocs how \"<task>\"):")
        for section in recipes:
            print("  %-44s %s" % (section[0], section[1].split(" › ")[-1]))
        return 0
    index = load_index()
    hits, terms = score_sections(index, query, kinds=("recipe",), limit=4)
    others, _ = score_sections(index, query, limit=6)
    others = [(s, d) for s, d in others if index.sections[d][4] != "recipe"][:4]
    if as_json:
        emit_json({"query": query,
                   "recipe": {"id": index.sections[hits[0][1]][0], "title": index.sections[hits[0][1]][1], "text": index.sections[hits[0][1]][6]} if hits else None,
                   "more_recipes": [hit_record(index, d, s, terms) for s, d in hits[1:]],
                   "docs": [hit_record(index, d, s, terms) for s, d in others]})
        return 0 if hits else 1
    if hits:
        section = index.sections[hits[0][1]]
        print("# %s\n%s:%d\n" % (section[1].split(" › ")[-1], section[2], section[3]))
        print(section[6])
        if len(hits) > 1:
            print("\nOther recipes: " + ", ".join(index.sections[d][0] for _, d in hits[1:]))
    else:
        print("No recipe matches %r; `tgdocs how` lists them." % query)
    if others:
        print("Related docs:")
        for score, doc in others:
            section = index.sections[doc]
            print("  %s  %s:%d" % (section[0], section[2], section[3]))
    return 0 if hits else 1


def command_module(args, as_json):
    import tgdocs_modules as tm
    if not args:
        sys.stderr.write("usage: tgdocs module <Name>\n")
        return 2
    data = modules_data()
    name = args[0]
    resolved = tm.resolve_module(data, name)
    if resolved is None:
        suggestions = tm.suggest_modules(data, name)
        sys.stderr.write("No module %r.%s\n" % (name, (" Did you mean: " + ", ".join(suggestions)) if suggestions else ""))
        return 1
    card = tm.module_card(ROOT, data, resolved, live=True)
    if as_json:
        emit_json(card)
        return 0
    print(tm.render_card(card))
    return 0


def command_modules(args, as_json):
    import tgdocs_modules as tm
    data = modules_data()
    hubs = "--hubs" in args
    words = [a.lower() for a in args if not a.startswith("--")]
    rows = tm.module_rows(data)
    if words:
        rows = [r for r in rows if all(w in (r["name"] + " " + r["purpose"]).lower() for w in words)]
    if hubs:
        rows.sort(key=lambda r: (-r["dependents"], r["name"]))
    if as_json:
        emit_json({"modules": rows})
        return 0
    for row in rows:
        purpose = row["purpose"]
        if len(purpose) > 110:
            purpose = purpose[:109] + "…"
        print("%-26s %-8s %3d← %s" % (row["name"], row["kind"], row["dependents"], purpose))
    return 0


def command_where(args, as_json):
    import tgdocs_where as tw
    query = " ".join(args).strip()
    if not query:
        sys.stderr.write("usage: tgdocs where \"<string, key, screen id, lib.function, hook, type or function>\"\n")
        return 2
    result = tw.where(ROOT, query, modules_data())
    if as_json:
        emit_json(result)
    else:
        print(tw.render(result))
    return 0 if result["found"] else 1


def command_ios(args, as_json):
    import tgdocs_ios as ti
    import tgdocs_where as tw
    query = " ".join(a for a in args if not a.startswith("--")).strip()
    if not query:
        sys.stderr.write("usage: tgdocs ios \"<feature words, iOS or macOS string key, iOS accessor or type>\"\n")
        return 2
    result = ti.ios(ROOT, query, modules_data())
    if as_json:
        emit_json(result)
    else:
        body = tw.render(dict(result, found=True)) if result["sections"] else ""
        print(body if result["found"] else (body + "\n\nNothing found for %r." % query).strip())
    return 0 if result["found"] else 1


def command_lint(args, as_json):
    import tgdocs_lint as tl
    problems = tl.lint(ROOT, [path for path, _, _, _ in doc_sources()])
    if as_json:
        emit_json({"problems": problems})
    else:
        for problem in problems:
            print("%s:%d: %s" % (problem["path"], problem["line"], problem["message"]))
        print("%d problem(s)" % len(problems))
    return 1 if problems else 0


def main(argv):
    try:
        return run(argv)
    except CacheWriteError as error:
        sys.stderr.write("tgdocs: %s\n" % error)
        return 2


def run(argv):
    as_json = "--json" in argv
    args = [a for a in argv if a != "--json"]
    if not args or args[0] in ("-h", "--help", "help"):
        print(USAGE)
        return 0
    command, rest = args[0], args[1:]
    if command == "search":
        return command_search(rest, as_json)
    if command == "show":
        return command_show(rest, as_json)
    if command == "how":
        return command_how(rest, as_json)
    if command == "module":
        return command_module(rest, as_json)
    if command == "modules":
        return command_modules(rest, as_json)
    if command == "where":
        return command_where(rest, as_json)
    if command == "ios":
        return command_ios(rest, as_json)
    if command == "lint":
        return command_lint(rest, as_json)
    if command == "reindex":
        modules_data(force=True)
        index = load_index(force=True)
        print("Indexed %d sections, %d terms in %s" % (len(index.sections), len(index.terms), rel(CACHE_DIR)))
        return 0
    return command_search(args, as_json)

