import re

OPEN = {"(": ")", "[": "]", "{": "}"}
CLOSE = {")", "]", "}"}


def skip_string(s, i):
    if s.startswith('"""', i):
        j = i + 3
        while j < len(s):
            if s[j] == "\\":
                if j + 1 < len(s) and s[j + 1] == "(":
                    j = match(s, j + 1) + 1
                    continue
                j += 2
                continue
            if s.startswith('"""', j):
                return j + 3
            j += 1
        return len(s)
    j = i + 1
    while j < len(s):
        c = s[j]
        if c == "\\":
            if j + 1 < len(s) and s[j + 1] == "(":
                j = match(s, j + 1) + 1
                continue
            j += 2
            continue
        if c == '"':
            return j + 1
        if c == "\n":
            return j
        j += 1
    return len(s)


def strip_comments(s):
    out = []
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        if c == '"':
            j = skip_string(s, i)
            out.append(s[i:j])
            i = j
        elif s.startswith("//", i):
            j = s.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i))
            i = j
        elif s.startswith("/*", i):
            depth = 0
            j = i
            while j < n:
                if s.startswith("/*", j):
                    depth += 1
                    j += 2
                elif s.startswith("*/", j):
                    depth -= 1
                    j += 2
                    if depth == 0:
                        break
                else:
                    j += 1
            out.append("".join(ch if ch == "\n" else " " for ch in s[i:j]))
            i = j
        else:
            out.append(c)
            i += 1
    return "".join(out)


def match(s, i):
    want = [OPEN[s[i]]]
    j = i + 1
    while j < len(s):
        c = s[j]
        if c == '"':
            j = skip_string(s, j)
            continue
        if c in OPEN:
            want.append(OPEN[c])
        elif c in CLOSE:
            if not want or c != want[-1]:
                return j
            want.pop()
            if not want:
                return j
        j += 1
    return len(s) - 1


def split_top(s, sep=","):
    parts = []
    depth = 0
    start = 0
    i = 0
    while i < len(s):
        c = s[i]
        if c == '"':
            i = skip_string(s, i)
            continue
        if c in OPEN:
            depth += 1
        elif c in CLOSE:
            depth -= 1
        elif c == sep and depth == 0:
            parts.append(s[start:i])
            start = i + 1
        i += 1
    tail = s[start:]
    if tail.strip() or parts:
        parts.append(tail)
    return [p.strip() for p in parts]


LABEL = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)\s*:(?!:)\s*(.*)$", re.S)


def call_args(text):
    out = []
    for part in split_top(text):
        if not part:
            continue
        m = LABEL.match(part)
        if m and not part.startswith("."):
            out.append((m.group(1), m.group(2).strip()))
        else:
            out.append((None, part))
    return out


def parse_call(expr):
    expr = expr.strip()
    m = re.match(r"^(InputDataEntry)?\.?([A-Za-z_][A-Za-z0-9_.]*)\s*(\()?", expr)
    if not m:
        return None, [], ""
    name = m.group(2)
    if not m.group(3):
        return name, [], expr[m.end():]
    open_at = m.end() - 1
    close = match(expr, open_at)
    return name, call_args(expr[open_at + 1:close]), expr[close + 1:]


def arg(args, label, default=None):
    for k, v in args:
        if k == label:
            return v
    return default


def find_func(src, name_re):
    m = re.search(r"func\s+(" + name_re + r")\s*(<[^>]*>)?\s*\(", src)
    if not m:
        return None
    p = src.index("(", m.end() - 1)
    pe = match(src, p)
    b = src.index("{", pe)
    be = match(src, b)
    return {"name": m.group(1), "params": src[p + 1:pe], "header": src[m.start():b], "body": src[b + 1:be], "start": m.start(), "end": be + 1, "sig_tail": src[pe + 1:b]}


CONTINUE_END = re.compile(r"(&&|\|\||[+\-*/=<>?:,(\[{]|\bin|\breturn)\s*$")
CONTINUE_START = re.compile(r"^\s*(\.|&&|\|\||\?|:|[+\-*/]\s|==|!=|>=|<=|\)|\]|\}\s*else|else\b|\{)")


def statements(body):
    out = []
    i = 0
    n = len(body)
    cur = []
    depth = 0
    while i < n:
        c = body[i]
        if c == '"':
            j = skip_string(body, i)
            cur.append(body[i:j])
            i = j
            continue
        if c in OPEN:
            depth += 1
        elif c in CLOSE:
            depth -= 1
        if depth == 0 and (c == "\n" or c == ";"):
            text = "".join(cur)
            rest = body[i + 1:]
            nxt = rest.lstrip()
            if text.strip() and c == "\n" and (CONTINUE_END.search(text.rstrip()) or CONTINUE_START.match(nxt)):
                cur.append(c)
                i += 1
                continue
            if text.strip():
                out.append(text.strip())
            cur = []
            i += 1
            continue
        cur.append(c)
        i += 1
    if "".join(cur).strip():
        out.append("".join(cur).strip())
    return out


def split_if(stmt):
    branches = []
    s = stmt
    while True:
        m = re.match(r"^(else\s+)?if\s+", s)
        if m:
            k = m.end()
            depth = 0
            j = k
            while j < len(s):
                c = s[j]
                if c == '"':
                    j = skip_string(s, j)
                    continue
                if c in "([":
                    depth += 1
                elif c in ")]":
                    depth -= 1
                elif c == "{" and depth == 0:
                    break
                j += 1
            cond = s[k:j].strip()
            e = match(s, j)
            branches.append((cond, s[j + 1:e]))
            s = s[e + 1:].strip()
            if s.startswith("else"):
                s2 = s[4:].lstrip()
                if s2.startswith("if"):
                    s = "else " + s2
                    continue
                if s2.startswith("{"):
                    e2 = match(s2, 0)
                    branches.append((None, s2[1:e2]))
                return branches
            return branches
        return branches


def closure_parts(text):
    t = text.strip()
    if not t.startswith("{"):
        return None, t
    e = match(t, 0)
    inner = t[1:e]
    m = re.match(r"^\s*(\[[^\]]*\]\s*)?(\(?[A-Za-z_0-9,\s]*\)?)\s+in\b", inner)
    if m and m.group(2).strip():
        params = [p.strip() for p in m.group(2).strip("() ").split(",") if p.strip()]
        return params, inner[m.end():]
    m = re.match(r"^\s*\[[^\]]*\]\s*in\b", inner)
    if m:
        return [], inner[m.end():]
    return [], inner


def lines_of(text):
    return [l.rstrip() for l in text.strip("\n").split("\n")]


def dedent(lines):
    ind = min((len(l) - len(l.lstrip()) for l in lines if l.strip()), default=0)
    return [l[ind:] for l in lines]
