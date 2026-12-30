#!/usr/bin/env python3
import argparse
import collections
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PRELUDE = "packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom"
PRELUDE_FAMILIES = "packages/LoomTelegram/Sources/LoomTelegram/Resources/families"
TEMPLATE = "tools/loom/design-guide.template.md"
OUTPUT = "packages/LoomTelegram/Sources/LoomTelegram/Resources/design.md"
GUIDELINES = "docs/loom/design/guidelines.md"
SNIPPETS = "docs/loom/design/snippets.md"
THEMES = "tools/loom/theme/themes.json"
SCREENS = "packages/*/Sources/*/Loom/*.loom"

NUMBER = re.compile(r"^-?\d+(\.\d+)?$")
TOKEN = re.compile(r'^(?:\.([A-Za-z][A-Za-z0-9]*)|"([A-Za-z][A-Za-z0-9]*)(?:@[0-9.]+)?")$')
COLOR_CALL = re.compile(r'^color\(\s*(?:\.([A-Za-z][A-Za-z0-9]*)|"([A-Za-z][A-Za-z0-9]*)")')


class Unreadable(ValueError):
    pass


def relative(path):
    return os.path.relpath(os.path.join(ROOT, path), ROOT).replace(os.sep, "/")


def read(path):
    try:
        with open(os.path.join(ROOT, path), encoding="utf-8") as f:
            return f.read()
    except UnicodeDecodeError as error:
        raise Unreadable("%s is not UTF-8" % relative(path)) from error


def read_prelude():
    texts = [read(PRELUDE)]
    families = os.path.join(ROOT, PRELUDE_FAMILIES)
    for name in sorted(os.listdir(families)) if os.path.isdir(families) else []:
        if name.endswith(".loom"):
            texts.append(read(os.path.join(PRELUDE_FAMILIES, name)))
    return "\n".join(texts)


def strip_comments(text):
    out = []
    for line in text.split("\n"):
        in_string = False
        cut = len(line)
        i = 0
        while i < len(line) - 1:
            c = line[i]
            if c == "\\" and in_string:
                i += 2
                continue
            if c == '"':
                in_string = not in_string
            elif not in_string and c == "/" and line[i + 1] == "/":
                cut = i
                break
            i += 1
        out.append(line[:cut])
    return "\n".join(out)


def balanced(text, start):
    depth = 0
    in_string = False
    i = start
    while i < len(text):
        c = text[i]
        if in_string:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_string = False
        elif c == '"':
            in_string = True
        elif c in "([":
            depth += 1
        elif c in ")]":
            depth -= 1
            if depth == 0:
                return text[start + 1:i]
        i += 1
    return None


def split_args(args):
    parts = []
    depth = 0
    in_string = False
    current = ""
    i = 0
    while i < len(args):
        c = args[i]
        if in_string:
            current += c
            if c == "\\" and i + 1 < len(args):
                current += args[i + 1]
                i += 2
                continue
            if c == '"':
                in_string = False
        elif c == '"':
            in_string = True
            current += c
        elif c in "([{":
            depth += 1
            current += c
        elif c in ")]}":
            depth -= 1
            current += c
        elif c == "," and depth == 0:
            parts.append(current.strip())
            current = ""
        else:
            current += c
        i += 1
    if current.strip():
        parts.append(current.strip())
    positional = []
    labeled = {}
    for part in parts:
        m = re.match(r"^([A-Za-z][A-Za-z0-9]*)\s*:\s*(.+)$", part, re.S)
        if m and not part.startswith('"'):
            labeled[m.group(1)] = m.group(2).strip()
        else:
            positional.append(part)
    return positional, labeled


def mask_strings(text):
    out = list(text)
    in_string = False
    i = 0
    while i < len(text):
        c = text[i]
        if in_string:
            if c != "\n":
                out[i] = " "
            if c == "\\" and i + 1 < len(text):
                if text[i + 1] != "\n":
                    out[i + 1] = " "
                i += 2
                continue
            if c == '"':
                in_string = False
        elif c == '"':
            in_string = True
            out[i] = " "
        i += 1
    return "".join(out)


def calls(text, name, modifier):
    prefix = r"\." if modifier else r"(?<![.\w])"
    masked = mask_strings(text)
    for m in re.finditer(prefix + re.escape(name) + r"\s*\(", masked):
        args = balanced(text, m.end() - 1)
        if args is not None:
            yield args


def number(value):
    if value is None or not NUMBER.match(value):
        return None
    f = float(value)
    return int(f) if f.is_integer() else f


def token(value):
    if value is None:
        return None
    m = TOKEN.match(value) or COLOR_CALL.match(value)
    if not m:
        return None
    return m.group(1) or m.group(2)


def squash(value):
    out = []
    in_string = False
    pending_space = False
    i = 0
    while i < len(value):
        c = value[i]
        if in_string:
            out.append(c)
            if c == "\\" and i + 1 < len(value):
                out.append(value[i + 1])
                i += 2
                continue
            if c == '"':
                in_string = False
        elif c == '"':
            if pending_space and out:
                out.append(" ")
            pending_space = False
            in_string = True
            out.append(c)
        elif c.isspace():
            pending_space = True
        else:
            if pending_space and out:
                out.append(" ")
            pending_space = False
            out.append(c)
        i += 1
    return "".join(out)


def top(counter, limit, render=str):
    items = sorted(counter.items(), key=lambda kv: (-kv[1], str(kv[0])))[:limit]
    text = ", ".join("%s ×%d" % (render(k), v) for k, v in items) if items else "—"
    return text.replace("|", "\\|")


def code(value):
    return "`%s`" % value


def prelude_components(prelude):
    components = collections.OrderedDict()
    for m in re.finditer(r"^component ([A-Z][A-Za-z0-9]*)\s*\(", prelude, re.M):
        params = balanced(prelude, m.end() - 1) or ""
        body_start = prelude.find("{", m.end() + len(params))
        body = balanced_braces(prelude, body_start) if body_start >= 0 else ""
        components[m.group(1)] = {"params": squash(params), "content": re.search(r"\bcontent\b", body or "") is not None}
    return components


def balanced_braces(text, start):
    depth = 0
    in_string = False
    i = start
    while i < len(text):
        c = text[i]
        if in_string:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_string = False
        elif c == '"':
            in_string = True
        elif c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return text[start + 1:i]
        i += 1
    return ""


def normalize_param(param):
    depth = 0
    in_string = False
    i = 0
    while i < len(param):
        c = param[i]
        if in_string:
            if c == "\\" and i + 1 < len(param):
                i += 2
                continue
            if c == '"':
                in_string = False
        elif c == '"':
            in_string = True
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "=" and depth == 0:
            left = squash(param[:i])
            right = squash(param[i + 1:])
            return "%s = %s" % (left, right)
        i += 1
    return squash(param)


def short_params(params, limit=7):
    names = [normalize_param(n) for n in params_list(params)]
    if len(names) > limit:
        return ", ".join(names[:limit]) + ", …"
    return ", ".join(names)


def params_list(params):
    out = []
    depth = 0
    in_string = False
    current = ""
    i = 0
    while i < len(params):
        c = params[i]
        if in_string:
            current += c
            if c == "\\" and i + 1 < len(params):
                current += params[i + 1]
                i += 2
                continue
            if c == '"':
                in_string = False
            i += 1
            continue
        if c == '"':
            in_string = True
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        if c == "," and depth == 0:
            out.append(current.strip())
            current = ""
        else:
            current += c
        i += 1
    if current.strip():
        out.append(current.strip())
    return out


class Measure:
    def __init__(self):
        self.c = collections.defaultdict(collections.Counter)
        self.documents = 0

    def add(self, key, value):
        if value is not None:
            self.c[key][value] += 1

    def scan(self, text):
        self.documents += 1
        for args in calls(text, "cornerRadius", True):
            pos, lab = split_args(args)
            self.add("cornerRadius", number(pos[0]) if pos else None)
            if "curve" in lab:
                self.add("cornerCurve", lab["curve"].strip('"'))
        for args in calls(text, "glass", True):
            pos, lab = split_args(args)
            self.add("glassRadius", number(lab.get("radius")))
            self.add("glassTint", token(lab.get("tint")))
            if lab.get("appearance", "").startswith('"'):
                self.add("glassAppearance", lab["appearance"].strip('"'))
        for args in calls(text, "padding", True):
            pos, lab = split_args(args)
            if pos:
                self.add("padding", number(pos[0]))
            for side in ("h", "v", "top", "bottom", "leading", "trailing"):
                self.add("padding." + side, number(lab.get(side)))
        for args in calls(text, "margin", True):
            pos, lab = split_args(args)
            for side in ("h", "top", "leading"):
                self.add("margin." + side, number(lab.get(side)))
        for view in ("VStack", "HStack", "List", "LazyGrid", "Grid", "Wrap"):
            for args in calls(text, view, False):
                pos, lab = split_args(args)
                self.add("spacing." + view, number(lab.get("spacing")))
        for args in calls(text, "frame", True):
            pos, lab = split_args(args)
            w = number(lab.get("width"))
            h = number(lab.get("height"))
            self.add("frame.height", h)
            self.add("frame.minHeight", number(lab.get("minHeight")))
            if w is not None and w == h:
                self.add("frame.square", w)
        for args in calls(text, "Row", False):
            pos, lab = split_args(args)
            self.add("Row.height", number(lab.get("height", "40")))
        for args in calls(text, "RowSeparator", False):
            pos, lab = split_args(args)
            self.add("RowSeparator.inset", number(lab.get("inset", "0")))
        for args in calls(text, "PeerRow", False):
            pos, lab = split_args(args)
            self.add("PeerRow.height", number(lab.get("height", "50")))
            self.add("PeerRow.photo", number(lab.get("photo", "36")))
        for args in calls(text, "font", True):
            pos, lab = split_args(args)
            style = token(pos[0]) if pos else None
            if style:
                self.add("font.style", style)
            size = number(lab.get("size"))
            if size is not None:
                weight = lab.get("weight", "regular").strip('".')
                self.add("font.size", "%s %s" % (size, weight))
        seen = set()
        for modifier in ("color", "foreground", "fill", "background", "stroke", "border", "pressColor"):
            for args in calls(text, modifier, True):
                pos, lab = split_args(args)
                t = token(pos[0]) if pos else None
                if t and t != "clear":
                    kind = "background" if modifier == "background" else "text" if modifier in ("color", "foreground") else modifier
                    self.add("color." + kind, t)
                    self.add("color.any", t)
                    seen.add(t)
        for t in seen:
            self.add("color.screens", t)
        for m in re.finditer(r"^([A-Z][A-Za-z0-9]*)\s*[({]", text, re.M):
            self.add("root", m.group(1))
        for m in re.finditer(r"^meta ([A-Za-z]+) = (.+)$", text, re.M):
            if m.group(1) not in ("analytics", "ready"):
                self.add("meta", "%s = %s" % (m.group(1), m.group(2).strip()))
        for args in calls(text, "animation", True):
            if not args.strip():
                self.add("animation", "animation()")
                continue
            pos, lab = split_args(args)
            if pos and number(pos[0]) is not None:
                self.add("animation", "animation(%s)" % number(pos[0]))
            elif pos and pos[0].startswith("."):
                self.add("animation", "animation(%s)" % pos[0])
            elif "duration" in lab and number(lab["duration"]) is not None:
                curve = lab.get("curve", '"easeInOut"')
                self.add("animation", "animation(duration: %s, curve: %s)" % (number(lab["duration"]), squash(curve)))
            elif "spring" in lab:
                self.add("animation", "animation(%s)" % squash(args))
        for name in ("withAnimation", "animate"):
            for args in calls(text, name, False):
                pos, lab = split_args(args)
                value = number(pos[0]) if pos else None
                if value is None and not args.strip():
                    value = "default 0.25"
                if value is None and pos and pos[0].startswith("."):
                    value = pos[0]
                self.add("withAnimation", value)
        for name in ("transition", "contentTransition"):
            for args in calls(text, name, True):
                value = squash(args)
                if value.startswith("."):
                    self.add(name, '"%s"' % value[1:])
                elif value.startswith('"'):
                    self.add(name, value)
        for args in calls(text, "pressScale", True):
            self.add("pressScale", number(squash(args)) if args.strip() else "default")
        for args in calls(text, "pressOpacity", True):
            self.add("pressOpacity", number(squash(args)) if args.strip() else "default")
        for m in re.finditer(r"^meta (width|height|structuralAnimation) = (.+)$", text, re.M):
            self.add("meta." + m.group(1), number(m.group(2).strip()))


def document_usage(texts, names):
    components = set(names)
    calls = re.compile(r"(?<![.\w])([A-Z][A-Za-z0-9]*)\s*[({]")
    declarations = re.compile(r"^component ([A-Z][A-Za-z0-9]*)\b", re.M)
    usage = collections.Counter()
    for text in texts:
        masked = mask_strings(text)
        used = components.intersection(calls.findall(masked))
        usage.update(used.difference(declarations.findall(masked)))
    return usage


def theme_colors():
    try:
        themes = json.loads(read(THEMES))
    except (OSError, ValueError):
        return {}, {}
    return themes.get("Day", themes.get("Current", {})), themes.get("Night", {})


def hex_color(value):
    if not value:
        return "—"
    value = value.lower()
    if value.endswith("ff") and len(value) == 9:
        return value[:7]
    return value


def render(measure, texts, components):
    day, night = theme_colors()
    usage = document_usage(texts, list(components.keys()))
    sections = {}

    rows = ["| Component | Screens using it |", "|---|---|"]
    for name, count in sorted(usage.items(), key=lambda kv: (-kv[1], kv[0]))[:24]:
        info = components[name]
        params = short_params(info["params"], 5)
        signature = "%s(%s)%s" % (name, params, " { … }" if info["content"] else "")
        rows.append("| %s | %d |" % (code(signature), count))
    sections["components"] = "\n".join(rows)

    screens = measure.c["color.screens"]
    uses = measure.c["color.any"]
    rows = ["| Token | Day | Night | Screens | Uses |", "|---|---|---|---|---|"]
    ranked = [kv for kv in sorted(screens.items(), key=lambda kv: (-kv[1], kv[0])) if kv[1] >= 4][:20]
    for name, count in ranked:
        day_hex = hex_color(day.get("colors", {}).get(name))
        night_hex = hex_color(night.get("colors", {}).get(name))
        rows.append("| %s | %s | %s | %d | %d |" % (code("." + name), day_hex, night_hex, count, uses[name]))
    rows.append("")
    rows.append("As `.background`: " + top(measure.c["color.background"], 6, lambda t: "." + t) + ".")
    rows.append("As `.color`: " + top(measure.c["color.text"], 6, lambda t: "." + t) + ".")
    sections["colors"] = "\n".join(rows)

    rows = ["| What | Most used (×screens) |", "|---|---|"]
    rows.append("| top-level view | %s |" % top(measure.c["root"], 8, code))
    rows.append("| `meta` | %s |" % top(measure.c["meta"], 10, code))
    sections["structure"] = "\n".join(rows)

    fonts = day.get("fonts", {})
    rows = ["| Style | Size, weight | Uses |", "|---|---|---|"]
    styles = measure.c["font.style"]
    for name in sorted(fonts.keys(), key=lambda n: (-styles.get(n, 0), n)):
        size, weight = fonts[name]
        rows.append("| %s | %s %s | %d |" % (code("." + name), number(str(size)) if number(str(size)) is not None else size, weight, styles.get(name, 0)))
    rows.append("")
    rows.append("Explicit `font(size:weight:)`: " + top(measure.c["font.size"], 8) + ".")
    sections["fonts"] = "\n".join(rows)

    values = [
        ("`.cornerRadius(n)`", top(measure.c["cornerRadius"], 8)),
        ("corner `curve:`", top(measure.c["cornerCurve"], 3)),
        ("`.glass(radius:)`", top(measure.c["glassRadius"], 5)),
        ("`.glass(tint:)`", top(measure.c["glassTint"], 4, lambda t: "." + t)),
        ("`.glass(appearance:)`", top(measure.c["glassAppearance"], 3)),
        ("`.padding(n)`", top(measure.c["padding"], 5)),
        ("`.padding(h:)`", top(measure.c["padding.h"], 8)),
        ("`.padding(v:)`", top(measure.c["padding.v"], 6)),
        ("`.padding(top:)`", top(measure.c["padding.top"], 6)),
        ("`.padding(bottom:)`", top(measure.c["padding.bottom"], 6)),
        ("`.padding(leading:)`", top(measure.c["padding.leading"], 6)),
        ("`.margin(h:)`", top(measure.c["margin.h"], 5)),
        ("`.margin(top:)`", top(measure.c["margin.top"], 5)),
        ("`.margin(leading:)`", top(measure.c["margin.leading"], 5)),
        ("`VStack(spacing:)`",top(measure.c["spacing.VStack"], 8)),
        ("`HStack(spacing:)`", top(measure.c["spacing.HStack"], 8)),
        ("`Row(height:)`", top(measure.c["Row.height"], 6)),
        ("`RowSeparator(inset:)`", top(measure.c["RowSeparator.inset"], 6)),
        ("`PeerRow(height:, photo:)`",top(measure.c["PeerRow.height"], 4) + "; photo " + top(measure.c["PeerRow.photo"], 4)),
        ("`.frame(height:)`", top(measure.c["frame.height"], 8)),
        ("square `.frame(width: n, height: n)`", top(measure.c["frame.square"], 8)),
        ("modal `meta width`", top(measure.c["meta.width"], 6)),
        ("modal `meta height`", top(measure.c["meta.height"], 6)),
    ]
    rows = ["| Property | Most used values (×uses) |", "|---|---|"] + ["| %s | %s |" % row for row in values]
    sections["values"] = "\n".join(rows)

    motion = [
        ("`.animation(…)`", top(measure.c["animation"], 6)),
        ("`withAnimation(s)`", top(measure.c["withAnimation"], 6)),
        ("`.transition(…)`", top(measure.c["transition"], 8)),
        ("`.contentTransition(…)`", top(measure.c["contentTransition"], 4)),
        ("`.pressScale(n)`", top(measure.c["pressScale"], 4)),
        ("`.pressOpacity(n)`", top(measure.c["pressOpacity"], 4)),
        ("`.pressColor(…)`", top(measure.c["color.pressColor"], 3, lambda t: "." + t)),
        ("`meta structuralAnimation`", top(measure.c["meta.structuralAnimation"], 3)),
    ]
    rows = ["| Motion | Most used (×uses) |", "|---|---|"] + ["| %s | %s |" % row for row in motion]
    sections["motion"] = "\n".join(rows)
    sections["summary"] = "%d screens" % measure.documents
    return sections


def screen_files():
    files = []
    for path in sorted(glob.glob(os.path.join(ROOT, SCREENS))):
        base = os.path.basename(path)
        if base.endswith(".test.loom") or base.endswith(".mock.loom"):
            continue
        if "/.build/" in path:
            continue
        files.append(path)
    return files


def embedded_doc(path):
    lines = []
    for line in read(path).split("\n"):
        if re.match(r"^\s*!\[[^\]]*\]\([^)]*\)\s*$", line):
            continue
        if line.startswith("# ") and not lines:
            continue
        if line.startswith("## "):
            line = "#" + line
        line = re.sub(r"\[([^\]]+)\]\((?!https?:)[^)]*\)", r"\1", line)
        lines.append(line)
    return "\n".join(lines).strip("\n")


def generate():
    prelude = strip_comments(read_prelude())
    components = prelude_components(prelude)
    measure = Measure()
    texts = []
    for path in screen_files():
        text = strip_comments(read(path))
        texts.append(text)
        measure.scan(text)
    sections = render(measure, texts, components)
    sections["guidelines"] = embedded_doc(GUIDELINES)
    sections["snippets"] = embedded_doc(SNIPPETS)
    template = read(TEMPLATE)

    def fill(m):
        key = m.group(1)
        if key not in sections:
            sys.exit("design-guide: unknown placeholder %s" % key)
        return sections[key]

    return re.sub(r"\{\{(\w+)\}\}", fill, template)


def main():
    parser = argparse.ArgumentParser(description="Generates the Telegram UI guidelines (loom docs design) from the prelude, the theme and the app's screens.")
    parser.add_argument("--check", action="store_true", help="exit 1 when the committed guide differs from a fresh one")
    parser.add_argument("--stdout", action="store_true", help="print instead of writing")
    options = parser.parse_args()
    try:
        text = generate()
    except Unreadable as error:
        sys.exit("design-guide: %s" % error)
    except OSError as error:
        sys.exit("design-guide: %s: %s" % (relative(error.filename or ""), error.strerror))
    target = os.path.join(ROOT, OUTPUT)
    if options.stdout:
        sys.stdout.write(text)
        return
    if options.check:
        try:
            current = read(OUTPUT)
        except (OSError, Unreadable):
            current = ""
        if current != text:
            sys.stderr.write("%s is stale; run python3 -I tools/loom/design-guide.py\n" % OUTPUT)
            sys.exit(1)
        return
    with open(target, "w", encoding="utf-8") as f:
        f.write(text)
    sys.stdout.write("wrote %s (%d bytes)\n" % (OUTPUT, len(text.encode("utf-8"))))


if __name__ == "__main__":
    main()
