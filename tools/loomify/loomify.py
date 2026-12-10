import argparse
import json
import os
import re
import subprocess
import sys

sys.dont_write_bytecode = True
script_directory = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [script_directory, os.path.dirname(script_directory)]
from swiftscan import arg, call_args, closure_parts, dedent, find_func, lines_of, match, parse_call, split_if, split_top, statements, strip_comments
import l10n as l10nmap

COLORS = {"text": "text", "accent": "accent", "redUI": "red", "grayText": "secondary", "listGrayText": "listGray", "greenUI": "green",
          "accentIcon": "accent", "grayIcon": "grayIcon", "listBackground": "background", "background": "card", "darkGrayText": "secondary"}
AREAS = {"SettingsUI": "settings", "PeerInfoUI": "peerinfo", "ChannelSettingsUI": "channel", "BoostUI": "boost", "StarsUI": "stars", "WalletUI": "wallet",
         "AIAssistantUI": "ai", "CallsUI": "calls", "DataUsageUI": "datausage", "SidebarUI": "sidebar", "AffiliateUI": "affiliate", "PeerMediaUI": "media",
         "CommunityUI": "community", "PaymentsUI": "payments", "PollResultsUI": "poll", "StoriesUI": "stories", "TranslateUI": "translate", "PassportUI": "passport"}


class Untranslatable(Exception):
    pass


def lower_first(s):
    return s[:1].lower() + s[1:]


def camel(name):
    parts = re.split(r"[^A-Za-z0-9]+", name)
    return lower_first("".join(p[:1].upper() + p[1:] for p in parts if p))


class Expr:
    TOKEN = re.compile(r'\s*(?:(?P<str>"(?:[^"\\]|\\.)*")|(?P<num>\d+(?:\.\d+)?)|(?P<id>[A-Za-z_][A-Za-z0-9_]*|`[A-Za-z_][A-Za-z0-9_]*`)|(?P<op>\?\?|&&|\|\||==|!=|<=|>=|\.\.<|\.\.\.|[-+*/%<>!?:.,()\[\]{}$&]))')

    def __init__(self, text):
        self.toks = []
        i = 0
        text = text.strip()
        while i < len(text):
            m = self.TOKEN.match(text, i)
            if not m or m.end() == i:
                raise Untranslatable(text)
            kind = m.lastgroup
            self.toks.append((kind, m.group(kind)))
            i = m.end()
        self.i = 0

    def peek(self, k=0):
        j = self.i + k
        return self.toks[j] if j < len(self.toks) else (None, None)

    def take(self):
        t = self.peek()
        self.i += 1
        return t

    def parse(self):
        node = self.ternary()
        if self.i != len(self.toks):
            raise Untranslatable("trailing")
        return node

    def ternary(self):
        c = self.binary(0)
        if self.peek() == ("op", "?"):
            self.take()
            a = self.ternary()
            if self.take() != ("op", ":"):
                raise Untranslatable("ternary")
            b = self.ternary()
            return ("tern", c, a, b)
        return c

    PREC = [["??"], ["||"], ["&&"], ["==", "!=", "<", ">", "<=", ">="], ["+", "-"], ["*", "/", "%"]]

    def binary(self, level):
        if level == len(self.PREC):
            return self.unary()
        left = self.binary(level + 1)
        while self.peek()[0] == "op" and self.peek()[1] in self.PREC[level]:
            op = self.take()[1]
            right = self.binary(level + 1)
            left = ("bin", op, left, right)
        return left

    def unary(self):
        if self.peek() in (("op", "!"), ("op", "-")):
            op = self.take()[1]
            return ("un", op, self.unary())
        return self.postfix()

    def postfix(self):
        kind, val = self.take()
        if kind == "op" and val == "(":
            inner = self.ternary()
            if self.take() != ("op", ")"):
                raise Untranslatable("paren")
            node = ("paren", inner)
        elif kind == "op" and val == ".":
            k2, v2 = self.take()
            if k2 != "id":
                raise Untranslatable("case")
            node = ("case", v2)
        elif kind == "op" and val == "[":
            items = []
            while self.peek() != ("op", "]"):
                items.append(self.ternary())
                if self.peek() == ("op", ","):
                    self.take()
            self.take()
            node = ("array", items)
        elif kind in ("str", "num", "id"):
            node = ("chain", (kind, val), [])
        else:
            raise Untranslatable(str(val))
        while True:
            t = self.peek()
            if t == ("op", "."):
                self.take()
                k2, v2 = self.take()
                if k2 not in ("id", "num"):
                    raise Untranslatable("member")
                node = ("member", node, v2)
            elif t == ("op", "("):
                self.take()
                args = []
                while self.peek() != ("op", ")"):
                    label = None
                    if self.peek()[0] == "id" and self.peek(1) == ("op", ":"):
                        label = self.take()[1]
                        self.take()
                    args.append((label, self.ternary()))
                    if self.peek() == ("op", ","):
                        self.take()
                    elif self.peek() != ("op", ")"):
                        raise Untranslatable("args")
                self.take()
                node = ("call", node, args)
            elif t == ("op", "!") and self.peek(1)[1] not in ("=",):
                if self.i + 1 < len(self.toks) and self.toks[self.i + 1][0] in ("id", "num", "str"):
                    break
                self.take()
            elif t == ("op", "?") and self.peek(1) == ("op", "."):
                self.take()
            else:
                break
        return node


def unparse(n):
    k = n[0]
    if k == "tern":
        return "%s ? %s : %s" % (unparse(n[1]), unparse(n[2]), unparse(n[3]))
    if k == "bin":
        return "%s %s %s" % (unparse(n[2]), n[1], unparse(n[3]))
    if k == "un":
        return n[1] + unparse(n[2])
    if k == "paren":
        return "(" + unparse(n[1]) + ")"
    if k == "case":
        return "." + n[1]
    if k == "array":
        return "[" + ", ".join(unparse(x) for x in n[1]) + "]"
    if k == "chain":
        return n[1][1]
    if k == "member":
        return unparse(n[1]) + "." + n[2]
    if k == "call":
        return unparse(n[1]) + "(" + ", ".join(("%s: " % l if l else "") + unparse(x) for l, x in n[2]) + ")"
    return "?"


def hint_of(text):
    ids = [i for i in re.findall(r"[A-Za-z_][A-Za-z0-9_]*", text) if i not in ("state", "arguments", "context", "peer", "true", "false", "nil", "self")]
    return ids[-1] if ids else "value"


def path_of(node):
    if node[0] == "chain" and node[1][0] == "id":
        return [node[1][1]]
    if node[0] == "member":
        p = path_of(node[1])
        return p + [node[2]] if p is not None else None
    return None


class Screen:
    def __init__(self, root, legacy_path, sid=None, screen_id=None, lib=None):
        self.root = root
        self.legacy_path = legacy_path
        self.sid = sid
        self.src = open(os.path.join(root, legacy_path), encoding="utf-8").read()
        self.code = strip_comments(self.src)
        pm = re.search(r"packages/([^/]+)/Sources/([^/]+)/", legacy_path)
        self.package = pm.group(1)
        self.module = pm.group(2)
        self.l10n = l10nmap.load(root)
        self.todos = 0
        self.rows = 0
        self.rows_todo = 0
        self.fields = {}
        self.item_fields = {}
        self.actions = {}
        self.handlers = {}
        self.slots = {}
        self.loop_vars = []
        self.locals = set()
        self.aliases = {}
        self.imports_loom = set()
        self.meta = []
        self.notes = []
        self.static_ids = []
        self.first_action = None
        self.icons_missing = set()
        self.analyze_controller()
        base = re.sub(r"(Modal)?(View)?Controller$", "", self.controller["name"])
        self.base = base[:1].upper() + base[1:]
        area = AREAS.get(self.package, self.package.replace("UI", "").lower())
        self.screen_id = screen_id or "%s.%s" % (area, self.base.lower())
        self.lib = lib or camel(self.base)
        self.state_type = self.base + "LegacyState"
        self.library_type = self.base + "LoomLibrary"
        self.lab_type = self.base + "LoomLab"

    def todo(self, text):
        self.todos += 1
        return "//TODOLOOM " + " ".join(text.split())

    def analyze_controller(self):
        code = self.code
        cands = []
        for m in re.finditer(r"(public\s+)?func\s+([A-Za-z0-9_]+)\s*(<[^>]*>)?\s*\(", code):
            f = find_func(code[m.start():], re.escape(m.group(2)))
            if f and "InputDataController(" in f["body"] and m.group(1):
                f["start"] += m.start()
                f["end"] += m.start()
                cands.append(f)
        if not cands:
            for m in re.finditer(r"func\s+([A-Za-z0-9_]+)\s*\(", code):
                f = find_func(code[m.start():], re.escape(m.group(1)))
                if f and "InputDataController(" in f["body"]:
                    f["start"] += m.start()
                    f["end"] += m.start()
                    cands.append(f)
        if not cands:
            raise SystemExit("loomify: no function building an InputDataController in " + self.legacy_path)
        self.controller = cands[0]
        body = self.controller["body"]
        self.modal = "InputDataModalController(" in body
        m = re.search(r"InputDataController\(", body)
        call = body[m.end() - 1:match(body, m.end() - 1) + 1]
        args = call_args(call[1:-1])
        self.title_expr = arg(args, "title", '""')
        self.has_done = (arg(args, "hasDone", "true") or "true").strip() != "false"
        self.analytics = None
        am = re.search(r"analyticsScreen\s*=\s*\.([A-Za-z0-9_]+)", body)
        if am:
            reg = open(os.path.join(self.root, "packages/AppAnalytics/Sources/AppAnalytics/AnalyticsRegistry.swift")).read()
            rm = re.search(r"case " + am.group(1) + r' = "([^"]+)"', reg)
            self.analytics = rm.group(1) if rm else None
        self.modal_button = None
        self.modal_size = None
        mi = re.search(r"ModalInteractions\(", body)
        if mi:
            margs = call_args(body[mi.end():match(body, mi.end() - 1)])
            self.modal_button = arg(margs, "acceptTitle")
        ms = re.search(r"InputDataModalController\((.*)", body, re.S)
        if ms:
            mcall = body[ms.start() + len("InputDataModalController"):]
            mcall = mcall[:match(mcall, 0) + 1]
            sz = arg(call_args(mcall[1:-1]), "size")
            if sz:
                nm = re.match(r"NSMakeSize\(\s*([\d.]+)\s*,\s*([\d.]+)\s*\)", sz)
                if nm:
                    self.modal_size = (int(float(nm.group(1))), int(float(nm.group(2))))
        self.close_button = bool(re.search(r"leftModalHeader\s*=\s*ModalHeaderData\(image:\s*theme\.icons\.modalClose", body))
        self.background_card = bool(re.search(r"getBackgroundColor\s*=\s*\{\s*theme\.colors\.background", body))
        self.validate = None
        vm = re.search(r"validateData\s*=\s*\{", body)
        if vm:
            b = vm.end() - 1
            self.validate = body[b:match(body, b) + 1]
        self.done_value = "updateDoneValue" in body
        self.reorder = "resortController" in body
        self.argument_closures = {}
        am2 = re.search(r"Arguments\(", body)
        if am2:
            acall = body[am2.end() - 1:match(body, am2.end() - 1) + 1]
            for k, v in call_args(acall[1:-1]):
                if k and v.strip().startswith("{"):
                    self.argument_closures[k] = v
        self.argument_types = {}
        cm = re.search(r"(final\s+)?class\s+Arguments\b", self.code)
        if cm:
            cb = self.code.index("{", cm.end())
            cls = self.code[cb:match(self.code, cb) + 1]
            im = re.search(r"init\s*\(", cls)
            if im:
                for k, v in call_args(cls[im.end():match(cls, im.end() - 1)]):
                    self.argument_types[k] = v.replace("@escaping", "").strip()
        self.entries_fn = find_func(self.code, r"[A-Za-z0-9_]*[eE]ntries")
        if not self.entries_fn:
            raise SystemExit("loomify: no entries function in " + self.legacy_path)
        em = re.search(r"var\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*\[InputDataEntry\]", self.entries_fn["body"])
        self.entries_var = em.group(1) if em else "entries"
        self.entries_params = call_args(self.entries_fn["params"])
        self.state_param = None
        for k, v in self.entries_params:
            for label in [k] + v.split()[:1]:
                pass
        pm = re.findall(r"(?:_\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([A-Za-z_][A-Za-z0-9_.]*)", self.entries_fn["params"])
        self.entry_param_names = {name: typ for name, typ in pm}
        for name, typ in pm:
            if typ == "State":
                self.state_param = name
        self.arguments_param = next((n for n, t in pm if t == "Arguments"), "arguments")

    def color(self, expr):
        m = re.match(r"^theme\.colors\.([A-Za-z]+)$", (expr or "").strip())
        if m and m.group(1) in COLORS:
            return COLORS[m.group(1)]
        return None

    def string_key(self, node):
        chain = path_of(node)
        if chain:
            if len(chain) == 3 and chain[0] == "L":
                return self.l10n.get(".".join(chain))
            if chain[:-1] in (["L10n"], ["Localization", "L10n"]):
                return self.l10n.get(chain[-1])
        if node[0] == "member" and node[1][0] == "call" and not node[1][2]:
            callee = path_of(node[1][1])
            if callee in (["strings"], ["Localization", "strings"]):
                return self.l10n.get(node[2])
        return None

    def field(self, swift, want, hint):
        base = camel(hint) or "value"
        for alias, target in self.aliases.items():
            swift = re.sub(r"(?<![.\w])%s\b" % re.escape(alias), target, swift)
        name = base
        n = 2
        while name in self.fields and self.fields[name][1] != swift:
            name = "%s%d" % (base, n)
            n += 1
        for alias, target in self.aliases.items():
            swift = re.sub(r"(?<![.\w])%s\b" % re.escape(alias), target, swift)
        self.fields[name] = (want, swift)
        if self.loop_vars:
            lv = self.loop_vars[-1]
            if re.search(r"\b" + re.escape(lv["swift"]) + r"\b", swift):
                self.fields.pop(name)
                lv["fields"][name] = (want, swift)
                return "%s.%s" % (lv["loom"], name)
        return "data." + name

    def tr(self, swift, want="any", hint="value"):
        swift = (swift or "").strip()
        if not swift:
            return '""'
        try:
            node = Expr(swift).parse()
            return self.node(node, want)
        except Untranslatable:
            return self.field(swift, want, hint)

    def sub(self, n, want):
        try:
            return self.node(n, want)
        except Untranslatable:
            text = unparse(n)
            return self.field(text, want, ("is" + hint_of(text)[:1].upper() + hint_of(text)[1:]) if want == "bool" and n[0] == "bin" else hint_of(text))

    def node(self, n, want):
        k = n[0]
        if k == "tern":
            return "%s ? %s : %s" % (self.sub(n[1], "bool"), self.sub(n[2], want), self.sub(n[3], want))
        if k == "bin":
            op = n[1]
            if op == "??":
                return "%s ?? %s" % (self.node(n[2], want), self.node(n[3], want))
            sub = "bool" if op in ("&&", "||") else "any"
            if op in ("==", "!=") and n[3][0] == "case":
                return "%s %s \"%s\"" % (self.node(n[2], "enum"), op, n[3][1])
            if op in ("&&", "||"):
                return "%s %s %s" % (self.sub(n[2], sub), op, self.sub(n[3], sub))
            return "%s %s %s" % (self.node(n[2], sub), op, self.node(n[3], sub))
        if k == "un":
            if n[1] == "!" and n[2][0] == "member" and n[2][2] == "isEmpty":
                return "count(%s) > 0" % self.node(n[2][1], "list")
            return n[1] + self.sub(n[2], "bool" if n[1] == "!" else "number")
        if k == "paren":
            return "(" + self.node(n[1], want) + ")"
        if k == "case":
            if n[1] in ("none",):
                return "nil"
            return '"%s"' % n[1]
        if k == "array":
            return "[" + ", ".join(self.node(x, "any") for x in n[1]) + "]"
        if k == "chain":
            kind, val = n[1]
            if kind == "num":
                return val
            if kind == "str":
                if "\\(" in val:
                    return self.interp(val)
                return val
            if val in ("true", "false", "nil"):
                return val
            if val in self.aliases:
                return self.field(self.aliases[val], want, val)
            if val in self.locals:
                return val
            for lv in self.loop_vars:
                if val == lv["swift"]:
                    return lv["loom"]
                if val == lv.get("index"):
                    return lv["loom_index"]
            raise Untranslatable(val)
        if k == "member":
            key = self.string_key(n)
            if key:
                return 'l10n("%s")' % key
            p = path_of(n)
            if p and p[-1] == "isEmpty":
                return "(count(%s) == 0)" % self.node(n[1], "list")
            if p and p[-1] == "count":
                return "count(%s)" % self.node(n[1], "list")
            if p and len(p) == 3 and p[0] == "theme" and p[1] == "colors" and p[2] in COLORS:
                return '"%s"' % COLORS[p[2]]
            if p and p[0] in self.aliases:
                p = self.aliases[p[0]].split(".") + p[1:]
            if p and p[0] == (self.state_param or "state"):
                return self.field(".".join(p), want, p[-1])
            if p:
                for lv in self.loop_vars:
                    if p[0] == lv["swift"]:
                        name = p[-1]
                        lv["fields"][name] = (want, ".".join(p))
                        return "%s.%s" % (lv["loom"], name)
                if p[0] in self.locals:
                    return ".".join(p)
            raise Untranslatable("member")
        if k == "call":
            key = self.string_key(n[1])
            if key:
                args = ", ".join(self.node(a, "any") for _, a in n[2])
                return 'l10n("%s", %s)' % (key, args) if args else 'l10n("%s")' % key
            raise Untranslatable("call")
        raise Untranslatable(k)

    def interp(self, s):
        out = []
        i = 0
        body = s[1:-1]
        while i < len(body):
            if body.startswith("\\(", i):
                e = match(body, i + 1)
                out.append("\\(" + self.node(Expr(body[i + 2:e]).parse(), "string") + ")")
                i = e + 1
            else:
                out.append(body[i])
                i += 1
        return '"' + "".join(out) + '"'

    def text_of(self, swift, hint):
        swift = swift.strip()
        m = re.match(r"^\.(plain|markdown|attributed)\((.*)\)$", swift, re.S)
        if m:
            args = split_top(m.group(2))
            return m.group(1), self.tr(args[0], "string", hint), args[1:]
        return "plain", self.tr(swift, "string", hint), []

    def row_id(self, ident):
        ident = (ident or "").strip()
        m = re.match(r"^(?:InputDataIdentifier\()?\"?(_id_)?([A-Za-z0-9_]+)\"?\)?$", ident)
        if m and "(" not in ident:
            return '"%s"' % m.group(2).strip("_"), m.group(2).strip("_")
        m = re.match(r"^_id_([A-Za-z0-9_]+)\((.*)\)$", ident)
        if m:
            name = m.group(1).strip("_")
            try:
                inner = self.node(Expr(m.group(2)).parse(), "string")
                if any(inner == lv["loom"] for lv in self.loop_vars):
                    inner += ".id"
                return '"%s_\\(%s)"' % (name, inner), name
            except Untranslatable:
                return '"%s"' % name, name
        m = re.match(r'^InputDataIdentifier\("(.*)"\)$', ident)
        if m:
            return '"%s"' % m.group(1), m.group(1)
        return '"%s"' % camel(ident) if ident else '"row%d"' % self.rows, camel(ident) or "row"

    def action_call(self, swift, rowname, params=None):
        swift = (swift or "").strip()
        if not swift or swift == "nil":
            return None
        argsname = self.arguments_param
        m = re.match(r"^%s\.([A-Za-z0-9_]+)$" % argsname, swift)
        if m:
            name = m.group(1)
            self.declare_action(name)
            return "%s.%s()" % (self.lib, name)
        params, body = closure_parts(swift)
        if params is not None:
            stmts = [s for s in statements(body) if s.strip()]
            if len(stmts) == 1:
                cm = re.match(r"^%s\??\.([A-Za-z0-9_]+)\((.*)\)$" % argsname, stmts[0], re.S)
                if cm:
                    name = cm.group(1)
                    targs = []
                    for _, a in call_args(cm.group(2)):
                        try:
                            targs.append(self.node(Expr(a).parse(), "any"))
                        except Untranslatable:
                            targs.append(self.field(a, "any", name + "Arg"))
                    self.declare_action(name, len(targs))
                    return "%s.%s(%s)" % (self.lib, name, ", ".join(targs))
            name = camel(rowname + "Tap")
            self.declare_action(name, 0, legacy=body)
            return "%s.%s()" % (self.lib, name)
        return None

    def declare_action(self, name, arity=None, legacy=None):
        if name in self.actions:
            return
        typ = self.argument_types.get(name, "")
        closure = self.argument_closures.get(name)
        cparams, cbody = closure_parts(closure) if closure else ([], None)
        if arity is None:
            tm = re.match(r"^\((.*?)\)\s*->", typ)
            arity = len([x for x in split_top(tm.group(1)) if x]) if tm else 0
        names = (cparams or [])[:arity]
        names += ["value%d" % i if i else "value" for i in range(len(names), arity)]
        self.actions[name] = {"params": [n if n != "_" else "value" for n in names], "type": typ, "legacy": legacy if legacy is not None else cbody}

    def general(self, args, cond_depth):
        self.rows += 1
        rid, rname = self.row_id(arg(args, "identifier"))
        data = arg(args, "data", "")
        dname, dargs, _ = parse_call(data)
        name = self.tr(arg(dargs, "name", '""'), "string", rname + "Title")
        color = arg(dargs, "color")
        ctoken = self.color(color) if color else "text"
        typ = (arg(dargs, "type", ".none") or ".none").strip()
        viewtype = (arg(dargs, "viewType", ".legacy") or "").strip()
        enabled = arg(dargs, "enabled")
        enabled_t = self.tr(enabled, "bool", rname + "Enabled") if enabled and enabled.strip() != "true" else None
        icon = arg(dargs, "icon")
        desc = arg(dargs, "description")
        action = self.action_call(arg(dargs, "action"), rname)
        if arg(dargs, "disabledAction"):
            call = self.action_call(arg(dargs, "disabledAction"), rname + "Disabled")
            if call:
                self.handlers.setdefault("disabled(id)", []).append("if id == %s { %s }" % (rid, call))
        notes = []
        if arg(dargs, "menuItems"):
            notes.append(self.todo("menuItems: build ui.menu items in `on menu(id)` for %s (legacy: %s)" % (rid, arg(dargs, "menuItems"))))
        if ctoken is None:
            notes.append(self.todo("row colour %s" % color))
            ctoken = "text"
        for extra in ("afterNameImage", "nameAttributed", "theme", "descTextColor", "iconInset", "iconTextInset", "leftInset", "disableBorder"):
            if arg(dargs, extra):
                notes.append(self.todo("%s: %s" % (extra, arg(dargs, extra))))
        lead = []
        if icon and icon.strip() == "nil":
            icon = None
        if icon:
            im = re.match(r"^theme\.icons\.([A-Za-z0-9_]+)$", icon.strip())
            if im:
                lead.append('RowIcon(name: "icon.%s")' % im.group(1))
                if not self.icon_registered("icon." + im.group(1)):
                    self.icons_missing.add((im.group(1), icon.strip()))
            else:
                lead.append('RowIcon(name: "icon.%s") %s' % (rname, self.todo("icon %s" % icon)))
        en = ", enabled: %s" % enabled_t if enabled_t else ""
        title = 'RowTitle(text: %s%s%s)' % (name, ', color: "%s"' % ctoken if ctoken != "text" else "", en)
        tm = re.match(r"^\.([A-Za-z]+)(?:\((.*)\))?$", typ, re.S)
        tkind = tm.group(1) if tm else "?"
        targs = split_top(tm.group(2)) if tm and tm.group(2) else []
        trailing = []
        single = None
        if desc and desc.strip() != "nil":
            d = self.tr(desc, "string", rname + "Desc")
            title = "RowTitleDesc(title: %s, desc: %s%s)" % (name, d, en)
        if tkind == "none":
            if ctoken != "text" and not lead and not desc:
                single = 'ActionRow(title: %s, id: %s, color: "%s")' % (name, rid, ctoken)
        elif tkind == "next":
            if not lead and not desc and not enabled_t:
                single = "LinkRow(title: %s, id: %s)" % (name, rid)
            else:
                trailing = ["RowNext()"]
        elif tkind == "nextContext":
            v = self.tr(targs[0], "string", rname + "Value")
            trailing = ["RowValue(text: %s).lineLimit(1).padding(leading: 16)" % v, "RowNext()"]
        elif tkind in ("context", "contextColored"):
            v = self.tr(targs[0], "string", rname + "Value")
            trailing = ["RowValue(text: %s).lineLimit(1).padding(leading: 16)" % v]
            if tkind == "contextColored":
                notes.append(self.todo("contextColored colour %s" % targs[1:]))
        elif tkind == "switchable":
            on = self.tr(targs[0], "bool", rname + "On")
            if not lead and not desc:
                single = "SwitchRow(title: %s, on: %s, id: %s%s)" % (name, on, rid, en)
            else:
                trailing = ["RowSwitch(on: %s%s)" % (on, en)]
                if arg(dargs, "switchAction"):
                    notes.append(self.todo("switchAction: %s" % arg(dargs, "switchAction")))
        elif tkind == "selectable":
            trailing = ["RowCheck(on: %s)" % self.tr(targs[0], "bool", rname + "Selected")]
        elif tkind == "selectableLeft":
            lead.insert(0, "Checkbox(selected: %s).padding(trailing: 10) %s" % (self.tr(targs[0], "bool", rname + "Selected"), self.todo("selectableLeft metrics: check against legacy")))
        elif tkind == "loading":
            trailing = ["RowLoading()"]
        elif tkind == "contextSelector":
            v = self.tr(targs[0], "string", rname + "Value")
            single = "SelectorRow(title: %s, value: %s, id: %s%s)" % (name, v, rid, en)
            items = targs[1] if len(targs) > 1 else ""
            self.handlers.setdefault("select(id)", []).append("if id == %s { ui.menu(\"%sPicked\", %sMenu()) }" % (rid, rname, rname))
            self.handlers.setdefault("menu(id)", []).append("if id == %s { ui.menu(\"%sPicked\", %sMenu()) }" % (rid, rname, rname))
            self.handlers.setdefault("%sPicked(value)" % rname, []).append(self.todo("apply the picked value (legacy items: %s)" % items))
            self.funcs.append("func %sMenu() = [] %s" % (rname, self.todo("menu records [\"title\":, \"id\":, \"icon\": \"menu_check_selected\" for the current] from %s" % items)))
            self.imports_loom.add("ui")
        else:
            trailing = [self.todo("row type %s" % typ)]
        if viewtype.startswith(".legacy") or viewtype.startswith(".modern"):
            notes.append(self.todo("viewType %s is not a card row" % viewtype))
        if single is None:
            height = ", height: 48" if desc and desc.strip() != "nil" else ""
            en_row = ", enabled: %s" % enabled_t if enabled_t else ""
            body = "; ".join(lead + [title, "Spacer()"] + trailing)
            single = "Row(id: %s%s%s) { %s }" % (rid, height, en_row, body)
        if action:
            single += ".onTap { %s }" % action
            if self.first_action is None and cond_depth == 0 and not self.loop_vars:
                self.first_action = (rid, action)
        if cond_depth == 0 and not self.loop_vars and '\\(' not in rid:
            self.static_ids.append(rid.strip('"'))
        if any("TODOLOOM" in x for x in notes + trailing + lead):
            self.rows_todo += 1
        return {"kind": "row", "lines": notes + [single], "icon": bool(lead and icon), "custom": False}

    def icon_registered(self, name):
        if not hasattr(self, "_icons"):
            self._icons = open(os.path.join(self.root, "Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift")).read()
        return ('"%s"' % name) in self._icons

    def desc(self, args):
        text = arg(args, "text", '""')
        data = arg(args, "data", "")
        _, dargs, _ = parse_call(data)
        vt = (arg(dargs, "viewType", "") or "").strip()
        kind, t, extra = self.text_of(text, "text")
        notes = []
        color = arg(dargs, "color")
        if color and self.color(color) != "listGray":
            notes.append(self.todo("desc colour %s" % color))
        for extra_key in ("detectBold", "alignment", "centerViewAlignment", "multipleLines", "rightItem", "inset", "fontSize"):
            if arg(dargs, extra_key):
                notes.append(self.todo("desc %s: %s" % (extra_key, arg(dargs, extra_key))))
        if kind == "markdown" and extra:
            lh = extra[0]
            lm = re.match(r"^linkHandler\s*:\s*(.*)$", lh, re.S)
            if lm:
                params, body = closure_parts(lm.group(1))
                self.handlers.setdefault("link(url)", []).append(self.todo("legacy linkHandler: %s; use navigate.link(url) or a library action" % " ".join(body.split())))
        if kind == "attributed":
            notes.append(self.todo("attributed text: build spans"))
        if vt.startswith(".textTopItem"):
            comp = "Header"
        elif vt.startswith(".textBottomItem"):
            comp = "Footer"
        else:
            comp = "Footer"
            notes.append(self.todo("desc viewType %s" % vt))
        return {"kind": "block", "lines": notes + ["%s(text: %s)" % (comp, t)]}

    def section(self, args):
        typ = (arg(args, "type", ".normal") or ".normal").strip()
        m = re.match(r"^\.(customModern|custom)\(\s*([\d.]+)\s*\)$", typ)
        if typ in (".normal", ".legacy") or (m and float(m.group(2)) == 20):
            return {"kind": "block", "lines": ["SectionGap()"]}
        if m:
            return {"kind": "block", "lines": ["SectionGap().frame(height: %s)" % m.group(2).rstrip("0").rstrip(".")]}
        return {"kind": "block", "lines": ["SectionGap() " + self.todo("section %s" % typ)]}

    def input(self, args):
        self.rows += 1
        rid, rname = self.row_id(arg(args, "identifier"))
        slot = camel(rname)
        value = arg(args, "value", "")
        vm = re.match(r"^\.string\((.*)\)$", value.strip(), re.S)
        initial = self.tr(vm.group(1), "string", rname) if vm else None
        self.slots[slot] = ('""', initial)
        ph = self.tr(arg(args, "inputPlaceholder", '""'), "string", rname + "Placeholder")
        limit = (arg(args, "limit", "0") or "0").strip()
        mode = (arg(args, "mode", ".plain") or "").strip()
        parts = ["text: $%s" % slot, "id: %s" % rid]
        if ph not in ('""',):
            parts.append("placeholder: %s" % ph)
        if limit not in ("0",):
            parts.append("limit: %s" % (limit if limit.isdigit() else self.tr(limit, "number", rname + "Limit")))
        if mode == ".secure":
            parts.append("secure: true")
        notes = []
        err = arg(args, "error")
        if err and err.strip() != "nil":
            notes.append(self.todo("input error %s: show InputError(text:) under the card" % err))
        flt = arg(args, "filter", "")
        if flt and flt.strip() not in ("{ $0 }", "{$0}"):
            notes.append(self.todo("input filter %s" % " ".join(flt.split())))
        placeholder = arg(args, "placeholder")
        if placeholder and placeholder.strip() != "nil":
            notes.append(self.todo("input placeholder item %s" % " ".join(placeholder.split())))
        if any("TODOLOOM" in x for x in notes):
            self.rows_todo += 1
        return {"kind": "row", "lines": notes + ["InputRow(%s)" % ", ".join(parts)], "icon": False, "custom": False}

    def custom(self, args):
        self.rows += 1
        rid, rname = self.row_id(arg(args, "identifier"))
        item = arg(args, "item", "")
        params, body = closure_parts(item)
        body = body or ""
        cm = re.search(r"([A-Z][A-Za-z0-9_]*(?:RowItem|Item))\(", body) or re.search(r"(make[A-Za-z]*Item)\(", body)
        cls = cm.group(1) if cm else "?"
        cargs = call_args(body[cm.end():match(body, cm.end() - 1)]) if cm else []
        vt = (arg(cargs, "viewType", "") or "").strip()
        in_card = any(vt.startswith(x) for x in (".firstItem", ".lastItem", ".innerItem", ".singleItem")) or "bestGeneralViewType" in vt or "viewType" in vt
        lines = []
        kind = "row" if in_card else "block"
        if cls == "GeneralRowItem" and arg(cargs, "height"):
            return {"kind": "block", "lines": ["Spacer().frame(height: %s)" % self.tr(arg(cargs, "height"), "number", rname + "Height")]}
        if cls == "GeneralLoadingRowItem":
            return {"kind": "row", "lines": ["LoadingRow()"], "icon": False, "custom": True}
        if cls in ("AnimatedStickerHeaderItem",) or "makeStickerHeaderItem" in body:
            sm = re.search(r"LocalAnimatedSticker\.([A-Za-z0-9_]+)", body)
            text = arg(cargs, "text")
            if not text:
                im = re.search(r"\.initialize\(string:\s*([^,]+?),", body)
                text = ".plain(%s)" % im.group(1) if im else None
            t = '""'
            if text:
                _, t, _ = self.text_of(text, rname + "Text")
            src = '"lottie:%s"' % sm.group(1) if sm else '"lottie:TODO"'
            self.rows_todo += 0 if sm else 1
            return {"kind": "block", "lines": ([] if sm else [self.todo("sticker source")]) + ["StickerHeader(source: %s, text: %s)" % (src, t)]}
        if cls == "SelectSizeRowItem":
            lines = [self.todo("SelectSizeRowItem: value = index of current (%s) in sizes (%s), steps = titles (%s)" % (arg(cargs, "current"), arg(cargs, "sizes"), arg(cargs, "titles"))),
                     'StepSliderRow(value: 0, steps: [], id: %s)' % rid]
            self.handlers.setdefault("select(id, index)", []).append(self.todo("SelectSizeRowItem %s selectAction: %s" % (rid, " ".join((arg(cargs, "selectAction") or "").split()))))
            self.rows_todo += 1
            return {"kind": "row", "lines": lines, "icon": False, "custom": True}
        if cls == "PrecieSliderRowItem":
            mk = arg(cargs, "markers")
            sv = arg(cargs, "showValue")
            parts = ["value: %s" % self.tr(arg(cargs, "current", "0"), "number", rname + "Value"), "id: %s" % rid]
            if mk and mk.strip() != "[]":
                parts.append("markers: %s" % self.tr(mk, "list", rname + "Markers"))
            if sv:
                parts.append("showValue: %s" % self.tr(sv, "string", rname + "ShowValue"))
            self.handlers.setdefault("update(id, value)", []).append(self.todo("PrecieSliderRowItem %s update: %s" % (rid, " ".join((arg(cargs, "update") or "").split()))))
            return {"kind": "row", "lines": ["PreciseSliderRow(%s)" % ", ".join(parts)], "icon": False, "custom": True}
        if cls == "ShortPeerRowItem":
            self.imports_loom.add("peers")
            lines = [self.todo("ShortPeerRowItem: state peers = [] from peers.get(ids) and PeerRow fields (status, value, selection) from legacy args: %s" % ", ".join("%s: %s" % (k, " ".join(v.split())) for k, v in cargs if k in ("status", "inset", "interactionType", "generalType", "height", "photoSize"))),
                     "PeerRow(id: %s, avatar: \"\", title: \"\")" % rid]
            self.rows_todo += 1
            return {"kind": "row", "lines": lines, "icon": False, "custom": True}
        if cls == "SearchEmptyRowItem":
            self.rows_todo += 1
            return {"kind": "block", "lines": [self.todo("SearchEmptyRowItem: EmptyState(text:header:icon:) inside FillScreen(bottom:)")]}
        self.rows_todo += 1
        lines = [self.todo("custom row %s(%s)" % (cls, ", ".join("%s: %s" % (k, " ".join(v.split())[:80]) if k else " ".join(v.split())[:80] for k, v in cargs if k not in ("stableId",) and v.strip() not in ("initialSize", "stableId")))),
                 "Spacer().frame(height: 40).id(%s)" % rid]
        return {"kind": kind, "lines": lines, "icon": False, "custom": True}

    def entry(self, expr, cond_depth):
        name, args, rest = parse_call(expr)
        if name == "sectionId":
            return self.section(args)
        if name == "desc":
            return self.desc(args)
        if name == "general":
            return self.general(args, cond_depth)
        if name == "input":
            return self.input(args)
        if name == "custom":
            return self.custom(args)
        if name == "loading":
            self.rows_todo += 1
            return {"kind": "block", "lines": [self.todo("InputData .loading entry: FillScreen(bottom: 0) { LoadingState() }")]}
        self.rows += 1
        self.rows_todo += 1
        return {"kind": "block", "lines": [self.todo("entry %s" % " ".join(expr.split())[:200])]}

    def block(self, body, cond_depth=0):
        items = []
        for st in statements(body):
            st = st.strip()
            ev = re.escape(self.entries_var)
            m = re.match(r"^%s\.append\((.*)\)$" % ev, st, re.S)
            if m and not m.group(1).lstrip().startswith("contentsOf"):
                items.append(self.entry(m.group(1), cond_depth))
                continue
            if re.match(r"^(index|sectionId|sectionIndex|section|idx)\s*(\+=|-=|=)", st) or re.match(r"^(var|let)\s+(index|sectionId|sectionIndex|section|idx)\b", st):
                continue
            if re.match(r"^var\s+%s\b" % ev, st) or re.match(r"^return\s+%s\s*$" % ev, st):
                continue
            if st.startswith("if "):
                branches = []
                for cond, b in split_if(st):
                    if cond is None:
                        branches.append((None, self.block(b, cond_depth + 1)))
                        continue
                    lets = []
                    conds = []
                    for c in split_top(cond):
                        lm = re.match(r"^let\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$", c, re.S)
                        if lm and lm.group(1) == "_":
                            conds.append("%s != nil" % self.tr(lm.group(2), "any", "value"))
                        elif lm:
                            value = self.tr(lm.group(2), "any", lm.group(1))
                            self.locals.add(lm.group(1))
                            lets.append("let %s = %s" % (lm.group(1), value))
                            conds.append("%s != nil" % value)
                        elif c.startswith("#available"):
                            conds.append("true")
                        elif c.startswith("case "):
                            conds.append("false " + self.todo("if %s" % c))
                        else:
                            conds.append(self.tr(c, "bool", "condition"))
                    inner = self.block(b, cond_depth + 1)
                    if lets:
                        inner = [{"kind": "block", "lines": lets}] + inner
                    branches.append((" && ".join(conds), inner))
                items.append({"kind": "if", "branches": branches})
                continue
            fm = re.match(r"^for\s+(?:\(\s*([A-Za-z_]+)\s*,\s*([A-Za-z_]+)\s*\)|([A-Za-z_][A-Za-z0-9_]*))\s+in\s+(.*?)\s*\{", st, re.S)
            if fm:
                b = st.index("{", fm.end() - 1)
                inner_body = st[b + 1:match(st, b)]
                src = fm.group(4)
                if fm.group(3):
                    var, idx = fm.group(3), None
                else:
                    idx, var = fm.group(1), fm.group(2)
                src = re.sub(r"\.enumerated\(\)$", "", src.strip())
                loom_var = var if var not in ("state", "data") else var + "Item"
                lv = {"swift": var, "loom": loom_var, "index": idx, "loom_index": "i", "fields": {}, "src": src}
                listexpr = self.tr(src, "list", var + "s")
                self.loop_vars.append(lv)
                inner = self.block(inner_body, cond_depth + 1)
                self.loop_vars.pop()
                if listexpr.startswith("data."):
                    fname = listexpr[5:]
                    self.item_fields[fname] = lv["fields"]
                items.append({"kind": "for", "var": loom_var, "list": listexpr, "items": inner, "key": "%s.id" % loom_var})
                continue
            lm = re.match(r"^(let|var)\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?::[^=]+)?=\s*(.*)$", st, re.S)
            sp = self.state_param or "state"
            if lm and re.match(r"^%s(\.[A-Za-z_][A-Za-z0-9_]*)+$" % sp, lm.group(3).strip()):
                self.aliases[lm.group(2)] = lm.group(3).strip()
                continue
            if lm:
                self.locals.add(lm.group(2))
                items.append({"kind": "block", "lines": ["let %s = %s" % (lm.group(2), self.tr(lm.group(3), "any", lm.group(2)))]})
                continue
            if st.startswith("switch "):
                items.append({"kind": "block", "lines": [self.todo("switch: " + " ".join(st.split())[:300])]})
                continue
            items.append({"kind": "block", "lines": [self.todo("swift: " + " ".join(st.split())[:300])]})
        return items

    def only_rows(self, items):
        for it in items:
            if it["kind"] == "row":
                continue
            if it["kind"] == "block" and all(l.startswith("let ") or l.startswith("//TODOLOOM") for l in it["lines"]):
                continue
            if it["kind"] == "if" and all(self.only_rows(b) for _, b in it["branches"]):
                continue
            if it["kind"] == "for" and self.only_rows(it["items"]):
                continue
            return False
        return True

    def has_row(self, items):
        for it in items:
            if it["kind"] == "row":
                return True
            if it["kind"] == "if" and any(self.has_row(b) for _, b in it["branches"]):
                return True
            if it["kind"] == "for" and self.has_row(it["items"]):
                return True
        return False

    def split_mixed(self, items):
        out = []
        flat = []
        for it in items:
            if it["kind"] == "if" and it["branches"] and it["branches"][0][0] == "true":
                flat.extend(it["branches"][0][1])
            else:
                flat.append(it)
        for it in flat:
            if it["kind"] == "if" and not self.only_rows([it]) and self.has_row([it]):
                heads, tails, ok = [], [], True
                for cond, branch in it["branches"]:
                    k = 0
                    while k < len(branch) and self.only_rows([branch[k]]):
                        k += 1
                    if not self.only_rows(branch[:k]) or self.has_row(branch[k:]):
                        ok = False
                        break
                    heads.append((cond, branch[:k]))
                    tails.append((cond, branch[k:]))
                if ok and any(h for _, h in heads):
                    out.append({"kind": "if", "branches": heads})
                    if any(t for _, t in tails):
                        out.append({"kind": "if", "branches": tails})
                    continue
            out.append(it)
        return out

    def emit(self, items, ind, out):
        items = self.split_mixed(items)
        i = 0
        while i < len(items):
            it = items[i]
            if self.is_cardable(it):
                group = []
                while i < len(items) and self.is_cardable(items[i]):
                    group.append(items[i])
                    i += 1
                tail = []
                while group and group[-1]["kind"] == "block":
                    tail.insert(0, group.pop())
                if not any(self.has_row([g]) for g in group):
                    for g in group:
                        self.emit_plain(g, ind, out)
                    continue
                trailing = ""
                last = group[-1]
                if last["kind"] == "row" and last.get("custom"):
                    trailing = "(trailing: 0)"
                out.append(ind + "Card%s {" % trailing)
                self.emit_rows(group, ind + "    ", out, [False, False])
                out.append(ind + "}")
                for g in tail:
                    self.emit_plain(g, ind, out)
                continue
            self.emit_plain(it, ind, out)
            i += 1

    def is_cardable(self, it):
        if it["kind"] == "row":
            return True
        if it["kind"] in ("if", "for"):
            return self.has_row([it]) and self.only_rows([it])
        if it["kind"] == "block" and all(l.startswith("let ") for l in it["lines"]):
            return True
        return False

    def emit_rows(self, group, ind, out, state):
        for it in group:
            if it["kind"] == "row":
                for l in it["lines"][:-1]:
                    out.append(ind + l)
                if state[0]:
                    out.append(ind + ("RowSeparator(inset: 30) " + self.todo("inset = icon width + 10") if state[1] else "RowSeparator()"))
                out.append(ind + it["lines"][-1])
                state[0] = True
                state[1] = it.get("icon", False)
            elif it["kind"] == "block":
                for l in it["lines"]:
                    out.append(ind + l)
            elif it["kind"] == "if":
                before = list(state)
                after = [False, False]
                for bi, (cond, branch) in enumerate(it["branches"]):
                    head = "if %s {" % cond if bi == 0 else ("} else if %s {" % cond if cond is not None else "} else {")
                    out.append(ind + head)
                    st = list(before)
                    self.emit_rows(branch, ind + "    ", out, st)
                    after = [after[0] or st[0], after[1] or st[1]]
                out.append(ind + "}")
                state[0], state[1] = before[0] or after[0], after[1]
            elif it["kind"] == "for":
                out.append(ind + "for %s, i in %s key %s {" % (it["var"], it["list"], it["key"]))
                st = [state[0], state[1]]
                if not state[0]:
                    sub = []
                    self.emit_rows(it["items"], ind + "    ", sub, [False, False])
                    first_sep = True
                    fixed = []
                    for l in sub:
                        fixed.append(l)
                    out.append(ind + "    if i > 0 { RowSeparator() }")
                    out.extend(fixed)
                else:
                    self.emit_rows(it["items"], ind + "    ", out, [True, state[1]])
                out.append(ind + "}")
                state[0] = True

    def emit_plain(self, it, ind, out):
        if it["kind"] in ("block", "row"):
            for l in it["lines"]:
                out.append(ind + l)
        elif it["kind"] == "if":
            for bi, (cond, branch) in enumerate(it["branches"]):
                head = "if %s {" % cond if bi == 0 else ("} else if %s {" % cond if cond is not None else "} else {")
                out.append(ind + head)
                self.emit(branch, ind + "    ", out)
            out.append(ind + "}")
        elif it["kind"] == "for":
            out.append(ind + "for %s, i in %s key %s {" % (it["var"], it["list"], it["key"]))
            self.emit(it["items"], ind + "    ", out)
            out.append(ind + "}")

    def default_of(self, want):
        return {"bool": "false", "string": '""', "number": "0", "list": "[]"}.get(want, "nil")

    def convert(self):
        self.funcs = []
        self.param_slots = {}
        for name, typ in self.entry_param_names.items():
            if typ in ("Bool", "String", "Int", "Int32", "Int64") and name not in (self.state_param, self.arguments_param):
                self.param_slots[name] = {"Bool": "false", "String": '""'}.get(typ, "0")
                self.locals.add(name)
        items = self.block(self.entries_fn["body"])
        body = []
        self.emit(items, "        ", body)
        out = []
        title = self.title_expr.strip()
        tl = None
        try:
            t = self.node(Expr(title).parse(), "string")
            km = re.match(r'^l10n\("([^"]+)"\)$', t)
            if km:
                tl = km.group(1)
        except Untranslatable:
            pass
        if tl:
            out.append('title "%s"' % tl)
        elif title not in ('""',):
            self.notes.append("title is data (%s): pass title: in the host" % title)
        if self.modal:
            out.append('meta presentation = "modal"')
            if self.modal_button:
                bk = None
                try:
                    bt = self.node(Expr(self.modal_button).parse(), "string")
                    bm = re.match(r'^l10n\("([^"]+)"\)$', bt)
                    bk = bm.group(1) if bm else None
                except Untranslatable:
                    pass
                out.append('meta button = "%s"' % (bk or "Modal.Done") + ("" if bk else " " + self.todo("button title %s" % self.modal_button)))
            if self.close_button:
                out.append("meta closeButton = true")
            if self.modal_size:
                out.append("meta width = %d" % self.modal_size[0])
                out.append("meta height = %d" % self.modal_size[1])
            if self.modal_button:
                out.append('meta returnKey = "primary"')
            if self.background_card:
                out.append('meta modalBackground = "card"')
        elif self.done_value or (self.has_done and self.validate):
            out.append('meta done = "Navigation.Done"')
        if self.analytics:
            out.append('meta analytics = "%s"' % self.analytics)
        uses_data = bool(self.fields or self.item_fields)
        if uses_data:
            out.append('meta ready = "data"')
        out.append("")
        imports = sorted(self.imports_loom | {self.lib} | ({"ui"} if self.modal else set()))
        for i in imports:
            out.append("import %s" % i)
        out.append("")
        record = ['"ready": false'] + ['"%s": %s' % (k, "[]" if k in self.item_fields else self.default_of(w)) for k, (w, _) in self.fields.items()]
        record += ['"%s": []' % k for k in self.item_fields if k not in self.fields]
        if uses_data:
            out.append("state data = [%s] from %s.state()" % (", ".join(record), self.lib))
        for slot, default in self.param_slots.items():
            out.append("state %s = %s" % (slot, default))
        for slot, (default, initial) in self.slots.items():
            out.append("state %s = %s" % (slot, default))
        if self.slots:
            inits = ["if %s == \"\" { %s = %s }" % (s, s, i) for s, (_, i) in self.slots.items() if i]
            if inits:
                self.handlers.setdefault("change(name)", []).append("if name == \"data\" { %s }" % "; ".join(inits))
        out.append("")
        for f in self.funcs:
            out.append(f)
        if self.funcs:
            out.append("")
        if self.validate:
            ev = "primary()" if self.modal else "done()"
            params, vbody = closure_parts(self.validate)
            legacy = " ".join((vbody or "").split())
            self.handlers.setdefault(ev, []).append(self.todo("validateData: " + legacy[:600]))
        if self.reorder:
            self.notes.append("legacy afterTransaction sets a resortController: use `for … key … { … }.onMove { … }` (E-031)")
            self.handlers.setdefault("move(from, to)", []).append(self.todo("reorder: legacy afterTransaction resortController"))
        for h, lines in self.handlers.items():
            if len(lines) == 1 and len(lines[0]) < 110:
                out.append("on %s { %s }" % (h, lines[0]))
            else:
                out.append("on %s {" % h)
                for l in lines:
                    out.append("    " + l)
                out.append("}")
        if self.handlers:
            out.append("")
        out.append("Screen {")
        if uses_data:
            out.append("    if data.ready {")
            out.extend(body)
            out.append("    }")
        else:
            out.extend(l[4:] for l in body)
        out.append("}")
        return "\n".join(out) + "\n"


def resolve_input(root, target, coord):
    if re.match(r"^S-\d+$", target):
        tasks = json.load(open(os.path.join(coord, "tasks", "tasks.json")))
        for t in tasks:
            if t["id"] == target:
                return t["path"], target
        raise SystemExit("loomify: %s not in tasks.json" % target)
    full = os.path.abspath(target)
    if full.startswith(root + "/"):
        return os.path.relpath(full, root), None
    return full if os.path.exists(full) else target, None


def host_params(screen):
    names, decls = [], []
    for label, v in call_args(screen.controller["params"]):
        if label is None:
            continue
        m = re.match(r"^(?:([A-Za-z_][A-Za-z0-9_]*)\s+)?(.*)$", v)
        full = "%s: %s" % (label, v)
        pm = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(.*)$", "%s %s" % (label, v)) if ":" in v else None
        name = label
        typ = v
        if pm and pm.group(1) != "_":
            name, typ = pm.group(2), pm.group(3)
        typ = re.sub(r"\s*=\s*[^,]+$", "", typ.strip())
        names.append(name)
        decls.append("%s: %s" % (name, typ))
    return names, decls


def main():
    ap = argparse.ArgumentParser(prog="loomify", description="Convert a legacy InputDataController screen into a Loom screen skeleton.")
    ap.add_argument("target", help="S-id or path to the legacy controller")
    ap.add_argument("--id", help="screen id (<area>.<screen>)")
    ap.add_argument("--lib", help="library name")
    ap.add_argument("--root", default=os.environ.get("TELEGRAMMACOS") or subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip())
    ap.add_argument("--coord", default=None)
    ap.add_argument("--dry-run", action="store_true", help="print the .loom only")
    ap.add_argument("--no-compile", action="store_true")
    a = ap.parse_args()
    root = a.root
    coord = a.coord or os.environ.get("LOOM_COORD") or os.path.join(os.path.dirname(root), "loom-ui-refactoring")
    path, sid = resolve_input(root, a.target, coord)
    s = Screen(root, path, sid, a.id, a.lib)
    loom = s.convert()
    s.host_param_names, s.host_params = host_params(s)
    s.host_state = []
    for slot in s.param_slots:
        if slot in s.host_param_names:
            typ = s.entry_param_names[slot]
            s.host_state.append((slot, {"Bool": ".bool(%s)", "String": ".string(%s)"}.get(typ, ".int(Int(%s))") % slot))
    s.host_title = None
    if 'title "' not in loom.split("\n")[0] and s.title_expr.strip() not in ('""',):
        s.host_title = s.title_expr.strip()
    if a.dry_run:
        sys.stdout.write(loom)
        print("\n// %d rows, %d with TODOLOOM, %d TODOLOOM markers" % (s.rows, s.rows_todo, s.todos), file=sys.stderr)
        return
    import swiftgen
    code = s.code
    fbody = s.controller["body"]
    pipeline = []
    skip = re.compile(r"^\s*(let\s+arguments\s*=\s*Arguments|controller\.validateData|let\s+modalInteractions|controller\.(leftModalHeader|rightModalHeader|getBackgroundColor|analyticsScreen)|return\s)")
    for l in dedent(lines_of(fbody)):
        if l.strip():
            pipeline.append(l)
    s.legacy_pipeline = pipeline[:160]
    srange, sbody = swiftgen.state_struct(code)
    removed = [(s.controller["start"], s.controller["end"])]
    while removed[0][0] > 0 and code[removed[0][0] - 1] in " \t":
        removed[0] = (removed[0][0] - 1, removed[0][1])
    mm = re.search(r"((?:public|private|fileprivate|internal)\s+)+$", code[:removed[0][0]])
    if mm:
        removed[0] = (mm.start(), removed[0][1])
    pm = re.match(r"(?s).*?(public\s+)$", code[:removed[0][0]][-20:])
    if srange:
        removed.append(srange)
    keep = []
    for (st, en) in swiftgen.top_decls(code):
        text = code[st:en]
        if re.match(r"^public\s+(final\s+)?(enum|struct|class|protocol|extension|typealias)\b", text) and not (st <= s.controller["start"] < en):
            keep.append(text.strip())
            removed.append((st, en))
    ids_needed = set()
    for k in keep:
        ids_needed |= set(re.findall(r"\b(_id_[A-Za-z0-9_]+)\b", k))
    keep_ids = []
    for (st, en) in swiftgen.top_decls(code):
        text = code[st:en].strip()
        im = re.match(r"^(?:private\s+|fileprivate\s+)?let\s+(_id_[A-Za-z0-9_]+)\b", text)
        if im and im.group(1) in ids_needed:
            keep_ids.append(text)
    state_ctor, state_todo = swiftgen.state_init(sbody) if sbody is not None else ("", False)
    loom_dir = os.path.join(root, "packages", s.package, "Sources", s.module, "Loom")
    src_dir = os.path.join(root, "packages", s.package, "Sources", s.module)
    os.makedirs(loom_dir, exist_ok=True)
    loom_path = os.path.join(loom_dir, s.screen_id + ".loom")
    outputs = {}
    outputs[loom_path] = loom
    outputs[os.path.join(src_dir, s.library_type + ".swift")] = swiftgen.library(s, swiftgen.imports_of(s.src), sbody)
    legacy_full = os.path.join(root, path)
    lab_src = swiftgen.lab(s, code, removed, state_ctor, state_todo)
    outputs[os.path.join(src_dir, s.lab_type + ".swift")] = lab_src
    outputs[legacy_full] = swiftgen.host(s, s.src, keep_ids + keep)
    tname, ttext = swiftgen.flow_test(s, "%s/Sources/%s/Loom/%s.loom" % (s.package, s.module, s.screen_id))
    outputs[os.path.join(root, "packages/LoomTelegram/Tests/LoomTelegramTests", tname + ".swift")] = ttext
    cache = os.path.join(os.environ.get("LOOMIFY_CACHE") or os.path.expanduser("~/Library/Caches/loomify"), s.screen_id)
    os.makedirs(cache, exist_ok=True)
    for p, text in outputs.items():
        with open(p, "w") as f:
            f.write(text)
        with open(os.path.join(cache, os.path.basename(p) + ".generated"), "w") as f:
            f.write(text)
    libs = swiftgen.patch_libraries(root, s)
    pkg = swiftgen.patch_package(root, s)
    compiled = "skipped"
    if not a.no_compile:
        r = subprocess.run(["swift", "run", "--package-path", os.path.join(root, "packages/LoomTelegramCLI"), "loomc-telegram", loom_path, "--prelude-telegram", "--skip-modules"], capture_output=True, text=True)
        compiled = "ok" if r.returncode == 0 else "FAILED:\n" + (r.stderr or r.stdout)[-1500:]
    rel = lambda p: os.path.relpath(p, root)
    meta = {"screen": s.screen_id, "sid": sid, "legacy": path, "rows": s.rows, "rows_todo": s.rows_todo, "todos": s.todos, "files": [rel(p) for p in outputs]}
    json.dump(meta, open(os.path.join(cache, "meta.json"), "w"), indent=1)
    print("loomify %s -> %s (%s)" % (path, s.screen_id, "modal" if s.modal else "pushed"))
    print("  rows: %d mapped, %d need work; %d TODOLOOM markers in total; %d actions, %d data fields" % (s.rows, s.rows_todo, s.todos + sum(1 for p, t in outputs.items() if p.endswith(".swift") for _ in re.findall("TODOLOOM", t)), len(s.actions), len(s.fields)))
    for p in outputs:
        print("  wrote " + rel(p))
    print("  TelegramLibraries: %s (library `%s`)" % (libs, s.lib))
    print("  Package.swift: %s" % (", ".join(pkg) if pkg else "already set up"))
    print("  compile: %s" % compiled)
    for name, src in sorted(s.icons_missing):
        print('  register "icon.%s": { icons.%s } in loomNamedImages (LoomUIInstall.swift)' % (name, name))
    for n in s.notes:
        print("  note: " + n)
    cs = swiftgen.callers(root, s.controller["name"], path)
    if cs:
        print("  callers (the host now returns an optional %s):" % ("ModalViewController" if s.modal else "ViewController"))
        for c in cs[:20]:
            print("    " + c[:160])
    print("  next: grep -rn TODOLOOM on the files above; parity: tools/parity-batch.sh %s" % s.screen_id)


if __name__ == "__main__":
    main()
