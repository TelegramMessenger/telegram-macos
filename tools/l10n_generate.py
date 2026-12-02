from collections import defaultdict


MASK64 = (1 << 64) - 1
PLURAL_FORMS = {"zeroHolder": "ZeroValueHolder", "zero": "zero", "one": "one", "two": "two", "few": "few", "many": "many", "other": "other"}
SWIFT_ESCAPES = {'"': '\\"', "\\": "\\\\", "\n": "\\n", "\r": "\\r", "\t": "\\t"}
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


def render_loom_keys(entries):
    keys = (f"    {swift_string(key)},\n" for key in sorted(entry.key for entry in entries))
    return LOOM_KEYS_DECLARATION + "".join(keys) + "]\n"


def is_generated(content):
    if content.startswith(LOOM_KEYS_DECLARATION.encode()):
        return True
    source = content.removeprefix(FOUNDATION_IMPORT.encode()).removeprefix(RUNTIME_IMPORT.encode()).lstrip(b"\n")
    return source.startswith(ACCESSOR_DECLARATION.encode()) and b"Localization.translate(key: " in source
