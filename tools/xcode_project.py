from pathlib import Path


class OpenStepPlistError(ValueError):
    pass


class _Parser:
    def __init__(self, text):
        self.text = text
        self.i = 0

    def error(self, message):
        line = self.text.count("\n", 0, self.i) + 1
        raise OpenStepPlistError(f"line {line}: {message}")

    def skip_space(self):
        while self.i < len(self.text):
            if self.text[self.i].isspace():
                self.i += 1
            elif self.text.startswith("//", self.i):
                end = self.text.find("\n", self.i + 2)
                self.i = len(self.text) if end < 0 else end + 1
            elif self.text.startswith("/*", self.i):
                end = self.text.find("*/", self.i + 2)
                if end < 0:
                    self.error("unterminated block comment")
                self.i = end + 2
            else:
                return

    def peek(self):
        self.skip_space()
        return self.text[self.i] if self.i < len(self.text) else ""

    def take(self, expected):
        if self.peek() != expected:
            self.error(f"expected {expected!r}")
        self.i += 1

    def quoted(self):
        self.take('"')
        out = []
        while self.i < len(self.text):
            c = self.text[self.i]
            self.i += 1
            if c == '"':
                value = "".join(out)
                try:
                    return value.encode("utf-16-le", "surrogatepass").decode("utf-16-le")
                except UnicodeError:
                    self.error("invalid Unicode escape")
            if c != "\\":
                out.append(c)
                continue
            if self.i >= len(self.text):
                break
            escape = self.text[self.i]
            self.i += 1
            simple = {"n": "\n", "r": "\r", "t": "\t", "b": "\b", "f": "\f", "\\": "\\", '"': '"', "'": "'"}
            if escape in simple:
                out.append(simple[escape])
            elif escape == "U":
                digits = self.text[self.i:self.i + 4]
                if len(digits) != 4 or any(c not in "0123456789abcdefABCDEF" for c in digits):
                    self.error("invalid Unicode escape")
                out.append(chr(int(digits, 16)))
                self.i += 4
            elif escape in "01234567":
                digits = escape
                for _ in range(2):
                    if self.i < len(self.text) and self.text[self.i] in "01234567":
                        digits += self.text[self.i]
                        self.i += 1
                    else:
                        break
                out.append(chr(int(digits, 8)))
            else:
                out.append(escape)
        self.error("unterminated string")

    def bare(self):
        start = self.i
        while self.i < len(self.text):
            c = self.text[self.i]
            if c.isspace() or c in "{}()=;,\"":
                break
            if self.text.startswith("//", self.i) or self.text.startswith("/*", self.i):
                break
            self.i += 1
        if self.i == start:
            self.error(f"unexpected character {self.text[self.i]!r}")
        return self.text[start:self.i]

    def data(self):
        self.take("<")
        end = self.text.find(">", self.i)
        if end < 0:
            self.error("unterminated data")
        digits = "".join(self.text[self.i:end].split())
        self.i = end + 1
        try:
            return bytes.fromhex(digits)
        except ValueError:
            self.error("invalid hexadecimal data")

    def array(self):
        self.take("(")
        values = []
        while True:
            c = self.peek()
            if c == "":
                self.error("unterminated array")
            if c == ")":
                self.i += 1
                return values
            values.append(self.value())
            c = self.peek()
            if c == ",":
                self.i += 1
            elif c != ")":
                self.error("expected ',' or ')' in array")

    def dictionary(self):
        self.take("{")
        values = {}
        while True:
            c = self.peek()
            if c == "":
                self.error("unterminated dictionary")
            if c == "}":
                self.i += 1
                return values
            key = self.value()
            if not isinstance(key, str):
                self.error("dictionary keys must be strings")
            self.take("=")
            values[key] = self.value()
            self.take(";")

    def value(self):
        c = self.peek()
        if c == "{":
            return self.dictionary()
        if c == "(":
            return self.array()
        if c == '"':
            return self.quoted()
        if c == "<":
            return self.data()
        if c == "":
            self.error("unexpected end of property list")
        return self.bare()

    def parse(self):
        result = self.value()
        self.skip_space()
        if self.i != len(self.text):
            self.error("trailing data after property list")
        return result


def loads(text):
    parser = _Parser(text)
    try:
        return parser.parse()
    except RecursionError:
        parser.error("property list nesting too deep")


def load(path):
    return loads(Path(path).read_text(encoding="utf-8"))
