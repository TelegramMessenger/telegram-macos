import re
from collections import defaultdict


MASK64 = (1 << 64) - 1
PLURAL_FORMS = {"zeroHolder": "ZeroValueHolder", "zero": "zero", "one": "one", "two": "two", "few": "few", "many": "many", "other": "other"}
SWIFT_ESCAPES = {'"': '\\"', "\\": "\\\\", "\n": "\\n", "\r": "\\r", "\t": "\\t", "\x7f": "\\u{7f}"}
ACCESSOR_DECLARATION = "enum L {\n"
LOOM_KEYS_DECLARATION = "private let generatedLoomLocalizationKeys = [\n"
RUNTIME_IMPORT = "import Localization\n\n"
FOUNDATION_IMPORT = "import Foundation\n"


def localization_hash(key):
    data = key.encode("utf-8")
    value = 0x243F6A8885A308D3 ^ len(data)
    for start in range(0, len(data), 8):
        word = int.from_bytes(data[start:start + 8], "little")
        value = ((value ^ word) * 0x9E3779B97F4A7C15) & MASK64
        value ^= value >> 29
    value ^= value >> 32
    value = (value * 0xD6E8FEB86659FD93) & MASK64
    return value ^ (value >> 32)


def swift_string(value):
    escaped = (SWIFT_ESCAPES.get(character, f"\\u{{{ord(character):x}}}" if ord(character) < 32 else character) for character in value)
    return '"' + "".join(escaped) + '"'


def hash_arguments(key):
    if not key.isascii():
        return ""
    if not key.endswith("_other"):
        return f", hash: 0x{localization_hash(key):016x}"
    base = key.removesuffix("_other")
    values = [f"{label}: 0x{localization_hash(f'{base}_{suffix}'):016x}" for label, suffix in PLURAL_FORMS.items()]
    return ", pluralHashes: .init(" + ", ".join(values) + ")"


def render_accessor(entry):
    name = entry.typed.rsplit(".", 1)[1]
    key = swift_string(entry.key)
    arguments = f"key: {key}" + hash_arguments(entry.key)
    if entry.params:
        names = [f"p{position}" for position in range(1, len(entry.params) + 1)]
        declaration = ", ".join(f"{param.label or '_'} {local}: {param.type}" for param, local in zip(entry.params, names))
        arguments += f", [{', '.join(names)}]"
        return f"static func {name}({declaration}) -> String {{ Localization.translate({arguments}) }}"
    if not entry.key.isascii():
        arguments += ", []"
    return f"static var {name}: String {{ Localization.translate({arguments}) }}"


def render(entries, *, import_runtime=True):
    groups = defaultdict(list)
    for entry in entries:
        groups[entry.typed.split(".", 1)[0]].append(entry)
    lines = []
    for index, namespace in enumerate(sorted(groups)):
        if index:
            lines.append("")
        lines.append(f"    enum {namespace} {{")
        lines.extend("        " + render_accessor(entry) for entry in sorted(groups[namespace], key=lambda entry: entry.typed))
        lines.append("    }")
    lines.append("}")
    includes = FOUNDATION_IMPORT + (RUNTIME_IMPORT if import_runtime else "\n")
    return includes + ACCESSOR_DECLARATION + "\n".join(lines) + "\n"


_NAME = rb"(?:[A-Za-z_]\w*|`[A-Za-z_]\w*`)"
_KEY = rb'"(?:[^"\\\n]|\\(?:["\\nrt]|u\{[0-9a-f]+\}))*"'
_PARAM = _NAME + rb" p\d+: (?:String|Int|Double|CChar)"
_PROPERTY = rb"var " + _NAME + rb": String"
_FUNCTION = rb"func " + _NAME + rb"\(" + _PARAM + rb"(?:, " + _PARAM + rb")*\) -> String"
_HASH = rb"0x[0-9a-f]{16}"
_PLURALS = rb", ".join(label.encode() + rb": " + _HASH for label in PLURAL_FORMS)
_NAMESPACE = re.compile(rb"    enum " + _NAME + rb" \{")
_ACCESSOR = re.compile(
    rb"        static (?:" + _PROPERTY + rb"|" + _FUNCTION + rb")"
    + rb" \{ Localization\.translate\(key: " + _KEY
    + rb"(?:, hash: " + _HASH + rb"|, pluralHashes: \.init\(" + _PLURALS + rb"\))?"
    + rb"(?:, \[(?:p\d+(?:, p\d+)*)?\])?\) \}"
)
_LOOM_KEY = re.compile(rb"    " + _KEY + rb",")


def is_generated(content):
    content = content.removesuffix(b"\n")
    if content.startswith(LOOM_KEYS_DECLARATION.encode()):
        rows = content.split(b"\n")
        return rows[-1] == b"]" and all(_LOOM_KEY.fullmatch(row) for row in rows[1:-1])
    source = content.removeprefix(FOUNDATION_IMPORT.encode()).removeprefix(RUNTIME_IMPORT.encode()).lstrip(b"\n")
    if not source.startswith(ACCESSOR_DECLARATION.encode()) or not source.endswith(b"\n}"):
        return False
    body = source.removeprefix(ACCESSOR_DECLARATION.encode()).removesuffix(b"\n}")
    for group in body.split(b"\n\n"):
        rows = group.split(b"\n")
        if len(rows) < 3 or not _NAMESPACE.fullmatch(rows[0]) or rows[-1] != b"    }":
            return False
        if not all(_ACCESSOR.fullmatch(row) for row in rows[1:-1]):
            return False
    return True
