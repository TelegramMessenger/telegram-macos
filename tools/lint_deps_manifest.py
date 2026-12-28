import re


class ManifestError(Exception):
    pass


class Token:
    __slots__ = ("kind", "text", "start", "end")

    def __init__(self, kind, text, start, end):
        self.kind = kind
        self.text = text
        self.start = start
        self.end = end

    def __repr__(self):
        return f"{self.kind}:{self.text}"


PUNCTUATION = ("...", "..<", "->", "==", "!=", "&&", "||", "+=", "-=", "??", "<=", ">=",
               "(", ")", "[", "]", "{", "}", ",", ":", ";", ".", "=", "+", "-", "*", "/", "!", "?", "<", ">", "&", "|", "@", "%", "^", "~")


def _skip_string(text, start):
    if text.startswith('"""', start):
        end = text.find('"""', start + 3)
        if end < 0:
            raise ManifestError(f"unterminated string at {start}")
        return end + 3, text[start + 3:end], "\\(" in text[start + 3:end]
    i = start + 1
    parts = []
    interpolated = False
    while i < len(text):
        c = text[i]
        if c == "\\":
            if i + 1 < len(text) and text[i + 1] == "(":
                interpolated = True
                depth = 0
                j = i + 1
                while j < len(text):
                    if text[j] == "(":
                        depth += 1
                    elif text[j] == ")":
                        depth -= 1
                        if depth == 0:
                            break
                    elif text[j] == '"':
                        j, _, _ = _skip_string(text, j)
                        continue
                    j += 1
                i = j + 1
                continue
            escape = text[i + 1] if i + 1 < len(text) else ""
            parts.append({"n": "\n", "t": "\t", "0": "\0"}.get(escape, escape))
            i += 2
            continue
        if c == '"':
            return i + 1, "".join(parts), interpolated
        if c == "\n":
            break
        parts.append(c)
        i += 1
    raise ManifestError(f"unterminated string at {start}")


DIRECTIVE_LEXEME = re.compile(r"(?P<space>[ \t\r\n]+)|(?P<line>//[^\n]*)|(?P<block>/\*)|(?P<string>\")|(?P<raw>#+\")|(?P<pound>#[A-Za-z_][A-Za-z0-9_]*)")
LEXEME = re.compile(
    DIRECTIVE_LEXEME.pattern
    + r"|(?P<ident>\$[0-9]+|[A-Za-z_][A-Za-z0-9_]*)|(?P<number>[0-9][0-9_]*(?:\.[0-9][0-9_]*)?)"
    r"|(?P<punct>" + "|".join(re.escape(p) for p in PUNCTUATION) + r")")


def _skip_block_comment(text, i):
    depth = 0
    n = len(text)
    while i < n:
        if text.startswith("/*", i):
            depth += 1
            i += 2
        elif text.startswith("*/", i):
            depth -= 1
            i += 2
            if depth == 0:
                return i
        else:
            i += 1
    return i


def tokenize(text, *, directives_only=False):
    tokens = []
    i = 0
    n = len(text)
    match = DIRECTIVE_LEXEME.search if directives_only else LEXEME.match
    while i < n:
        m = match(text, i)
        if m is None:
            if directives_only:
                break
            raise ManifestError(f"unexpected character {text[i]!r} at {i}")
        i = m.start()
        kind = m.lastgroup
        if kind == "space" or kind == "line":
            i = m.end()
        elif kind == "block":
            i = _skip_block_comment(text, i)
        elif kind == "string":
            end, value, interpolated = _skip_string(text, i)
            if not directives_only:
                tokens.append(Token("istring" if interpolated else "string", value, i, end))
            i = end
        elif kind == "raw":
            hashes = m.group(0)[:-1]
            multiline = text.startswith('"""', m.end() - 1)
            opening = m.end() + (2 if multiline else 0)
            closing = ('"""' if multiline else '"') + hashes
            end = text.find(closing, opening)
            if end < 0:
                raise ManifestError(f"unterminated raw string at {i}")
            value = text[opening:end]
            if not directives_only:
                tokens.append(Token("istring" if "\\" + hashes + "(" in value else "string", value, i, end + len(closing)))
            i = end + len(closing)
        else:
            tokens.append(Token(kind, m.group(0), i, m.end()))
            i = m.end()
    tokens.append(Token("eof", "", n, n))
    return tokens


class Node:
    __slots__ = ("kind", "a", "b", "c", "start", "end")

    def __init__(self, kind, start, end, a=None, b=None, c=None):
        self.kind = kind
        self.a = a
        self.b = b
        self.c = c
        self.start = start
        self.end = end


REMOVED_BY_NAME = re.compile(r'(\w+)\.(products|targets)\.removeAll \{ \$0\.name == "(\w+)" \}')
UNSUPPORTED_STATEMENTS = ("func", "struct", "enum", "extension", "class", "for", "while", "repeat", "switch", "guard", "do", "defer",
                          "return", "protocol", "typealias")
TYPE_NAMESPACES = ("Target", "Product", "Package", "PackageDescription", "SwiftSetting", "CSetting", "CXXSetting", "LinkerSetting",
                   "Resource", "Platform", "SupportedPlatform")
BINARY = {"||": 1, "&&": 2, "==": 3, "!=": 3, "<": 3, ">": 3, "<=": 3, ">=": 3, "??": 4, "+": 5, "-": 5, "*": 6, "/": 6}


class Parser:
    def __init__(self, text):
        self.text = text
        self.tokens = tokenize(text)
        self.i = 0

    def peek(self, offset=0):
        return self.tokens[min(self.i + offset, len(self.tokens) - 1)]

    def at(self, text, offset=0):
        t = self.peek(offset)
        return t.kind in ("punct", "ident") and t.text == text

    def take(self, text=None):
        t = self.tokens[self.i]
        if text is not None and not (t.text == text and t.kind in ("punct", "ident")):
            raise ManifestError(f"expected {text!r} at {t.start}, found {t.text!r}")
        self.i += 1
        return t

    def matching(self, index):
        pairs = {"(": ")", "[": "]", "{": "}"}
        opening = self.tokens[index].text
        depth = 0
        for j in range(index, len(self.tokens)):
            t = self.tokens[j]
            if t.kind != "punct":
                continue
            if t.text in pairs:
                depth += 1
            elif t.text in (")", "]", "}"):
                depth -= 1
                if depth == 0:
                    if t.text != pairs[opening]:
                        raise ManifestError(f"mismatched {opening!r} at {self.tokens[index].start}")
                    return j
        raise ManifestError(f"unbalanced {opening!r} at {self.tokens[index].start}")

    def statements(self, stop=None):
        result = []
        while True:
            t = self.peek()
            if t.kind == "eof" or (stop and t.kind == "punct" and t.text == stop):
                return result
            if t.kind == "punct" and t.text == ";":
                self.i += 1
                continue
            result.append(self.statement())

    def skip_type(self):
        depth = 0
        while True:
            t = self.peek()
            if t.kind == "eof":
                return
            if t.kind == "punct":
                if t.text in ("(", "[", "<"):
                    depth += 1
                elif t.text in (")", "]", ">"):
                    depth -= 1
                elif depth == 0 and t.text in ("=", ",", ";", "{"):
                    return
            elif depth == 0 and self.i > 0 and t.start > 0 and "\n" in self.text[self.tokens[self.i - 1].end:t.start]:
                return
            self.i += 1

    def skip_block(self, first):
        depth = 0
        while self.peek().kind != "eof":
            t = self.peek()
            self.i += 1
            if t.kind == "punct" and t.text == "{":
                depth += 1
            elif t.kind == "punct" and t.text == "}":
                depth -= 1
                if depth == 0:
                    return
        raise ManifestError(f"`{first.text}` at {first.start} has no closing brace")

    def statement(self):
        t = self.peek()
        if t.kind == "ident" and t.text == "import":
            self.i += 1
            while self.peek().kind == "ident" or self.at("."):
                if self.peek().kind == "ident" and "\n" in self.text[self.tokens[self.i - 1].end:self.peek().start]:
                    break
                self.i += 1
            return Node("import", t.start, self.tokens[self.i - 1].end)
        if t.kind == "pound":
            raise ManifestError(f"{t.text} at {t.start} isn't supported in a manifest; use a literal array")
        if t.kind == "ident" and t.text in ("let", "var"):
            self.i += 1
            name = self.take()
            if self.at(":"):
                self.i += 1
                self.skip_type()
            value = None
            if self.at("="):
                self.i += 1
                value = self.expression()
            return Node("decl", t.start, self.tokens[self.i - 1].end, name.text, value)
        if t.kind == "ident" and t.text == "if":
            self.i += 1
            condition = self.expression(no_closure=True)
            self.take("{")
            body = self.statements("}")
            self.take("}")
            other = None
            if self.at("else"):
                self.i += 1
                if self.at("if"):
                    other = [self.statement()]
                else:
                    self.take("{")
                    other = self.statements("}")
                    self.take("}")
            return Node("if", t.start, self.tokens[self.i - 1].end, condition, body, other)
        if t.kind == "ident" and t.text in UNSUPPORTED_STATEMENTS:
            reason = f"`{t.text}` at {t.start} isn't supported in a manifest; use literal arrays and `deps.map`"
            if t.text not in ("for", "while"):
                raise ManifestError(reason)
            self.skip_block(t)
            return Node("unsupported", t.start, self.tokens[self.i - 1].end, reason)
        expr = self.expression()
        if self.peek().kind == "punct" and self.peek().text in ("=", "+=", "-="):
            op = self.take().text
            value = self.expression()
            is_field = expr.kind == "member" and expr.a is not None and expr.a.kind == "ident" and op == "="
            if (expr.kind != "ident" and not is_field) or op == "-=":
                return Node("unsupported", t.start, self.tokens[self.i - 1].end, f"the assignment at {t.start} isn't supported in a manifest; assign to a plain variable")
            return Node("assign", t.start, self.tokens[self.i - 1].end, expr, op, value)
        removed = REMOVED_BY_NAME.fullmatch(self.text[t.start:self.tokens[self.i - 1].end])
        if removed:
            return Node("remove", t.start, self.tokens[self.i - 1].end, *removed.groups())
        if not (expr.kind == "call" and expr.a.kind == "member" and expr.a.a.kind == "ident" and expr.a.b == "append"):
            return Node("unsupported", t.start, self.tokens[self.i - 1].end, f"the statement at {t.start} isn't supported in a manifest")
        return Node("expr", t.start, self.tokens[self.i - 1].end, expr)

    def expression(self, no_closure=False):
        condition = self.binary(0, no_closure)
        if self.at("?") and self.peek().start > 0 and self.text[self.peek().start - 1] in " \t\n":
            self.i += 1
            then = self.expression(no_closure)
            self.take(":")
            other = self.expression(no_closure)
            return Node("ternary", condition.start, other.end, condition, then, other)
        return condition

    def binary(self, level, no_closure):
        left = self.unary(no_closure)
        while True:
            t = self.peek()
            if t.kind == "ident" and t.text in ("as", "is"):
                self.i += 1
                if self.at("?") or self.at("!"):
                    self.i += 1
                self.skip_type()
                left = Node("opaque", left.start, self.tokens[self.i - 1].end)
                continue
            if t.kind != "punct" or t.text not in BINARY or BINARY[t.text] <= level:
                return left
            op = self.take().text
            right = self.binary(BINARY[op], no_closure)
            left = Node("binary", left.start, right.end, op, left, right)

    def unary(self, no_closure):
        t = self.peek()
        if t.kind == "ident" and t.text == "try":
            self.i += 1
            if self.at("?") or self.at("!"):
                self.i += 1
            return Node("opaque", t.start, self.unary(no_closure).end)
        if t.kind == "punct" and t.text in ("!", "-"):
            self.i += 1
            operand = self.unary(no_closure)
            return Node("unary", t.start, operand.end, t.text, operand)
        return self.postfix(self.primary(no_closure), no_closure)

    def arguments(self, closing):
        args = []
        while not self.at(closing):
            label = None
            if self.peek().kind == "ident" and self.at(":", 1):
                label = self.take().text
                self.take(":")
            value = self.expression()
            args.append((label, value))
            if self.at(","):
                self.i += 1
            elif not self.at(closing):
                raise ManifestError(f"expected ',' or {closing!r} at {self.peek().start}")
        return args

    def same_line(self):
        return "\n" not in self.text[self.tokens[self.i - 1].end:self.peek().start]

    def postfix(self, node, no_closure):
        while True:
            t = self.peek()
            if t.kind == "punct" and t.text == "." and self.peek(1).kind in ("ident", "number"):
                self.i += 1
                name = self.take()
                node = Node("member", node.start, name.end, node, name.text)
            elif t.kind == "punct" and t.text == "(" and self.same_line():
                self.i += 1
                args = self.arguments(")")
                end = self.take(")")
                node = Node("call", node.start, end.end, node, args)
            elif t.kind == "punct" and t.text == "[" and t.start == self.tokens[self.i - 1].end:
                self.i += 1
                args = self.arguments("]")
                end = self.take("]")
                node = Node("subscript", node.start, end.end, node, args)
            elif t.kind == "punct" and t.text == "{" and not no_closure and node.kind in ("member", "ident", "call", "implicit"):
                closure = self.closure()
                if node.kind == "call":
                    node = Node("call", node.start, closure.end, node.a, node.b + [(None, closure)])
                else:
                    node = Node("call", node.start, closure.end, node, [(None, closure)])
            elif t.kind == "punct" and t.text in ("!", "?") and t.start == self.tokens[self.i - 1].end:
                self.i += 1
            else:
                return node

    def closure(self):
        open_index = self.i
        close_index = self.matching(open_index)
        start = self.tokens[open_index].start
        end = self.tokens[close_index].end
        depth = 0
        has_in = False
        for j in range(open_index + 1, close_index):
            tok = self.tokens[j]
            if tok.kind == "punct" and tok.text in ("(", "[", "{"):
                depth += 1
            elif tok.kind == "punct" and tok.text in (")", "]", "}"):
                depth -= 1
            elif depth == 0 and tok.kind == "ident" and tok.text == "in":
                has_in = True
        body = None
        if not has_in:
            saved = self.i
            self.i = open_index + 1
            try:
                body = self.expression()
                if self.i != close_index:
                    body = None
            except ManifestError:
                body = None
            self.i = saved
        self.i = close_index + 1
        return Node("closure", start, end, body)

    def primary(self, no_closure):
        t = self.peek()
        if t.kind == "string":
            self.i += 1
            return Node("string", t.start, t.end, t.text)
        if t.kind == "istring":
            self.i += 1
            return Node("opaque", t.start, t.end)
        if t.kind == "number":
            self.i += 1
            return Node("number", t.start, t.end, t.text)
        if t.kind == "pound":
            self.i += 1
            return Node("opaque", t.start, t.end)
        if t.kind == "ident":
            self.i += 1
            if t.text in ("true", "false"):
                return Node("bool", t.start, t.end, t.text == "true")
            if t.text == "nil":
                return Node("nil", t.start, t.end)
            return Node("ident", t.start, t.end, t.text)
        if t.kind == "punct" and t.text == ".":
            self.i += 1
            name = self.take()
            return Node("implicit", t.start, name.end, name.text)
        if t.kind == "punct" and t.text == "[":
            self.i += 1
            if self.at(":") and self.at("]", 1):
                self.i += 2
                return Node("dict", t.start, self.tokens[self.i - 1].end, [])
            elements = []
            pairs = []
            while not self.at("]"):
                value = self.expression()
                if self.at(":"):
                    self.i += 1
                    pairs.append((value, self.expression()))
                else:
                    elements.append(value)
                if self.at(","):
                    self.i += 1
                elif not self.at("]"):
                    raise ManifestError(f"expected ',' or ']' at {self.peek().start}")
            end = self.take("]")
            if pairs:
                return Node("dict", t.start, end.end, pairs)
            return Node("array", t.start, end.end, elements)
        if t.kind == "punct" and t.text == "(":
            self.i += 1
            args = self.arguments(")")
            end = self.take(")")
            if len(args) == 1 and args[0][0] is None:
                return Node("paren", t.start, end.end, args[0][1])
            return Node("tuple", t.start, end.end, args)
        if t.kind == "punct" and t.text == "{":
            return self.closure()
        raise ManifestError(f"unexpected {t.text!r} at {t.start}")


class Opaque:
    def __repr__(self):
        return "<opaque>"


OPAQUE = Opaque()


class Call:
    __slots__ = ("name", "args", "start", "end")

    def __init__(self, name, args, start, end):
        self.name = name
        self.args = args
        self.start = start
        self.end = end

    def arg(self, label, default=None):
        for key, value in self.args:
            if key == label:
                return value
        return default

    def positional(self):
        return [value for key, value in self.args if key is None]

    def __repr__(self):
        return f".{self.name}({self.args})"


class Elem:
    __slots__ = ("value", "span", "origin")

    def __init__(self, value, span, origin):
        self.value = value
        self.span = span
        self.origin = origin


class SList:
    __slots__ = ("elems",)

    def __init__(self, elems):
        self.elems = elems

    def values(self):
        return [e.value for e in self.elems]


class STuple:
    __slots__ = ("labels", "values")

    def __init__(self, labels, values):
        self.labels = labels
        self.values = values


class Evaluator:
    def __init__(self, text):
        self.text = text
        self.env = {}

    def run(self, statements):
        for s in statements:
            self.exec(s)

    def exec(self, s):
        if s.kind == "decl":
            self.env[s.a] = self.eval(s.b) if s.b is not None else OPAQUE
        elif s.kind == "unsupported":
            raise ManifestError(s.a)
        elif s.kind == "assign":
            value = self.eval(s.c)
            if s.a.kind == "member":
                owner = self.env.get(s.a.a.a)
                if not isinstance(owner, Call):
                    raise ManifestError(f"the assignment at {s.start} needs a variable that holds a call such as Package(...)")
                owner.args = [arg for arg in owner.args if arg[0] != s.a.b] + [(s.a.b, value)]
            elif s.b == "=":
                self.env[s.a.a] = value
            elif s.b == "+=":
                self.env[s.a.a] = self.add(self.env.get(s.a.a, OPAQUE), value)
        elif s.kind == "remove":
            owner = self.env.get(s.a)
            if not isinstance(owner, Call):
                raise ManifestError(f"{s.a}.{s.b}.removeAll at {s.start} needs a variable that holds a call such as Package(...)")
            for label, value in owner.args:
                if label == s.b and isinstance(value, SList):
                    value.elems = [e for e in value.elems if not (isinstance(e.value, Call) and ("name", s.c) in e.value.args)]
        elif s.kind == "if":
            condition = self.eval(s.a)
            if condition is True:
                self.run(s.b)
            elif condition is False:
                self.run(s.c or [])
            else:
                self.run(s.b)
                self.run(s.c or [])
        elif s.kind == "expr":
            e = s.a
            name = e.a.a.a
            current = self.env.get(name)
            if not isinstance(current, SList) or len(e.b) != 1:
                raise ManifestError(f"{name}.append at {s.start} needs a variable that holds a literal array")
            label, arg = e.b[0]
            value = self.eval(arg)
            if label == "contentsOf":
                self.env[name] = self.add(current, value)
            else:
                self.env[name] = SList(current.elems + [Elem(value, (s.start, s.end), (s.start, s.end))])

    def add(self, left, right):
        if isinstance(left, SList) and isinstance(right, SList):
            return SList(left.elems + right.elems)
        if isinstance(left, str) and isinstance(right, str):
            return left + right
        if isinstance(left, (int, float)) and isinstance(right, (int, float)):
            return left + right
        if isinstance(left, SList) and right is OPAQUE:
            return SList(left.elems + [Elem(OPAQUE, None, None)])
        if left is OPAQUE and isinstance(right, SList):
            return SList([Elem(OPAQUE, None, None)] + right.elems)
        return OPAQUE

    def eval(self, node, scope=None):
        k = node.kind
        if k == "string":
            return node.a
        if k == "number":
            try:
                return int(node.a.replace("_", ""))
            except ValueError:
                return float(node.a.replace("_", ""))
        if k == "bool":
            return node.a
        if k == "nil":
            return None
        if k == "opaque" or k == "closure":
            return OPAQUE
        if k == "ident":
            if scope is not None and node.a in scope:
                return scope[node.a]
            return self.env.get(node.a, OPAQUE)
        if k == "paren":
            return self.eval(node.a, scope)
        if k == "array":
            return SList([self.element(e, scope) for e in node.a])
        if k == "dict":
            return OPAQUE
        if k == "tuple":
            return STuple([label for label, _ in node.a], [self.eval(v, scope) for _, v in node.a])
        if k == "implicit":
            return Call(node.a, [], node.start, node.end)
        if k == "member":
            base = self.eval(node.a, scope)
            if isinstance(base, STuple):
                if node.b.isdigit() and int(node.b) < len(base.values):
                    return base.values[int(node.b)]
                if node.b in base.labels:
                    return base.values[base.labels.index(node.b)]
            return OPAQUE
        if k == "call":
            return self.call(node, scope)
        if k == "subscript":
            if node.a.kind == "member" and node.a.b == "environment":
                return None
            return OPAQUE
        if k == "unary":
            value = self.eval(node.b, scope)
            if node.a == "!" and isinstance(value, bool):
                return not value
            return OPAQUE
        if k == "binary":
            left = self.eval(node.b, scope)
            right = self.eval(node.c, scope)
            if node.a == "+":
                return self.add(left, right)
            if node.a == "??":
                return right if left is None else (OPAQUE if left is OPAQUE else left)
            if node.a in ("==", "!=") and left is not OPAQUE and right is not OPAQUE and not isinstance(left, (SList, Call, STuple)) and not isinstance(right, (SList, Call, STuple)):
                return (left == right) == (node.a == "==")
            if node.a == "&&":
                if left is False or right is False:
                    return False
                if left is True and right is True:
                    return True
            if node.a == "||":
                if left is True or right is True:
                    return True
                if left is False and right is False:
                    return False
            return OPAQUE
        if k == "ternary":
            condition = self.eval(node.a, scope)
            if condition is True:
                return self.eval(node.b, scope)
            if condition is False:
                return self.eval(node.c, scope)
            then = self.eval(node.b, scope)
            other = self.eval(node.c, scope)
            if isinstance(then, SList) and isinstance(other, SList):
                return SList(then.elems + other.elems)
            return OPAQUE
        return OPAQUE

    def element(self, node, scope):
        value = self.eval(node, scope)
        span = (node.start, node.end) if scope is None else None
        return Elem(value, span, span)

    def call(self, node, scope):
        callee = node.a
        if callee.kind == "member" and callee.b in ("map", "flatMap", "compactMap") and node.b and node.b[-1][1].kind == "closure":
            base = self.eval(callee.a, scope)
            body = node.b[-1][1].a
            if base is None:
                return None
            if not isinstance(base, SList) or body is None:
                return OPAQUE
            out = []
            for elem in base.elems:
                value = self.eval(body, {"$0": elem.value})
                if callee.b == "flatMap":
                    if isinstance(value, SList):
                        out.extend(Elem(v.value, None, elem.origin) for v in value.elems)
                    else:
                        return OPAQUE
                elif callee.b == "compactMap" and value is None:
                    continue
                else:
                    out.append(Elem(value, None, elem.origin))
            return SList(out)
        args = [(label, self.eval(value, scope)) for label, value in node.b]
        if callee.kind == "implicit":
            return Call(callee.a, args, node.start, node.end)
        if callee.kind == "ident" and callee.a[:1].isupper():
            return Call(callee.a, args, node.start, node.end)
        if callee.kind == "member":
            root = callee.a
            while root.kind == "member":
                root = root.a
            if root.kind == "ident" and root.a in TYPE_NAMESPACES:
                return Call(callee.b, args, node.start, node.end)
        return OPAQUE


_DIRECTIVE = re.compile(r"[ \t]*#(if|elseif|else|endif)\b(.*)")

PLATFORM_OS_NAMES = {
    "macOS": ("macOS", "OSX"),
    "Linux": ("Linux",),
    "Windows": ("Windows",),
}


def _os_term_on_platform(term, condition, start, platform="macOS", architecture="arm64"):
    expression = term.strip()
    negated = False
    while expression.startswith("!"):
        negated = not negated
        expression = expression[1:].strip()
    match = re.fullmatch(r"(os|arch)\(\s*(\w+)\s*\)", expression)
    if match is None:
        raise ManifestError(f"#if {condition.strip()} at {start} isn't supported in a manifest; only os(...) and arch(...) conditions joined by || or && are")
    kind, arg = match.group(1), match.group(2)
    allowed = PLATFORM_OS_NAMES.get(platform, ()) if kind == "os" else (architecture,)
    return (arg in allowed) != negated


def _active_on_platform(condition, start, platform="macOS", architecture="arm64"):
    expression = condition.partition("//")[0].strip()
    return any(all(_os_term_on_platform(term, condition, start, platform, architecture) for term in clause.split("&&")) for clause in expression.split("||"))


def _blank(line):
    return "".join(c if c in "\r\n" else " " for c in line)


def platform_branches(text, platform="macOS", architecture="arm64"):
    if "#" not in text:
        return text
    directives = {t.start for t in tokenize(text, directives_only=True) if t.kind == "pound"}
    result = []
    stack = []
    active = True
    offset = 0
    for line in text.splitlines(keepends=True):
        match = _DIRECTIVE.match(line)
        if match is None or offset + line.index("#") not in directives:
            result.append(line if active else _blank(line))
            offset += len(line)
            continue
        kind, rest = match.group(1), match.group(2)
        if kind == "if":
            taken = _active_on_platform(rest, offset, platform, architecture)
            stack.append((active, taken))
            active = active and taken
        elif not stack:
            raise ManifestError(f"#{kind} at {offset} has no matching #if")
        elif kind == "elseif":
            parent, taken = stack[-1]
            branch = _active_on_platform(rest, offset, platform, architecture)
            active = parent and not taken and branch
            stack[-1] = (parent, taken or branch)
        elif kind == "else":
            parent, taken = stack[-1]
            active = parent and not taken
            stack[-1] = (parent, True)
        else:
            active = stack.pop()[0]
        result.append(_blank(line))
        offset += len(line)
    if stack:
        raise ManifestError("an #if in the manifest has no #endif")
    return "".join(result)


def macos_branches(text):
    return platform_branches(text, "macOS")


_PORTABLE_FLAG = re.compile(r'\blet\s+(\w+)\s*=\s*[\w.]+\.environment\["LOOM_PORTABLE"\]\s*==\s*"1"')


def _block_end(tokens, opening):
    depth = 0
    for index in range(opening, len(tokens)):
        depth += {"{": 1, "}": -1}.get(tokens[index].text, 0) if tokens[index].kind not in ("string", "istring") else 0
        if depth == 0:
            return index
    raise ManifestError(f"a block at {tokens[opening].start} has no end")


def platform_graph(text, platform="macOS", portable=False, architecture="arm64"):
    text = platform_branches(text, platform, architecture)
    flag = _PORTABLE_FLAG.search(text)
    if flag is None:
        return text
    tokens = tokenize(text)
    values = [token.text for token in tokens]
    for index, value in enumerate(values):
        for condition in ([flag.group(1)], ["!", flag.group(1)]):
            opening = index + 1 + len(condition)
            if value != "if" or values[index + 1:opening + 1] != [*condition, "{"]:
                continue
            closing = _block_end(tokens, opening)
            negated = len(condition) == 2
            blank_then = negated if portable else not negated
            if not blank_then:
                if values[closing + 1:closing + 3] != ["else", "{"]:
                    continue
                opening, closing = closing + 2, _block_end(tokens, closing + 2)
            start, end = tokens[opening].end, tokens[closing].start
            text = text[:start] + "".join(map(_blank, text[start:end].splitlines(keepends=True))) + text[end:]
    return text


def mac_graph(text):
    return platform_graph(text, "macOS", False)


def evaluate(text, platform="macOS", portable=False, architecture="arm64"):
    text = platform_graph(text, platform=platform, portable=portable, architecture=architecture)
    parser = Parser(text)
    statements = parser.statements()
    evaluator = Evaluator(text)
    evaluator.run(statements)
    return evaluator.env
