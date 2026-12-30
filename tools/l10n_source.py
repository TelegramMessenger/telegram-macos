from __future__ import annotations

from bisect import bisect_right
from collections.abc import Iterator
from dataclasses import dataclass, replace
from pathlib import Path
import json
import re
from typing import Literal


@dataclass(frozen=True)
class Target:
    name: str
    swift_dir: Path
    sources: tuple[Path, ...]
    package_dir: Path
    manifest: Path | None = None
    explicit_sources: bool = False


@dataclass(frozen=True)
class Reference:
    file: Path
    line: int
    spelling: str
    kind: Literal["key", "legacy", "typed"]
    begin: int
    end: int
    argument_begins: tuple[int, ...] = ()
    alias_declaration: tuple[int, int] | None = None
    required: bool = True


class Token:
    __slots__ = ("text", "start", "end", "kind", "interpolation")

    def __init__(
        self,
        text: str,
        start: int,
        end: int,
        kind: Literal["word", "string", "symbol", "interpolated"],
        interpolation: tuple[list[Token], ...] = (),
    ):
        self.text = text
        self.start = start
        self.end = end
        self.kind = kind
        self.interpolation = interpolation


TOKEN = re.compile(
    r'(?:(?:\s+|//[^\r\n]*)+)|(/\*)|(\#+/)|(\#*"""|\#*")|(`[^\n`]+`|[^\W\d]\w*)|(==|!=|\?\?|.)',
    re.DOTALL,
)
COMMENT_END = re.compile(r'/\*|\*/')
UNICODE_ESCAPE = re.compile(r"\{([0-9a-fA-F]{1,8})\}")
_STRING_PATTERNS: dict[tuple[str, str], re.Pattern[str]] = {}
ESCAPE = {"n": "\n", "r": "\r", "t": "\t", "0": "\0", '"': '"', "\\": "\\"}
OPEN_TO_CLOSE = {"(": ")", "[": "]", "{": "}"}
CLOSE = set(OPEN_TO_CLOSE.values())
REGEX_PREFIX_SYMBOLS = frozenset(("(", "[", "{", ",", ":", ";", "=", "==", "!=", "?", "??", "+", "-", "*", "/", "%", "&", "|", "^", "~"))
REGEX_PREFIX_WORDS = frozenset((
    "await", "case", "default", "else", "guard", "if", "in", "let", "return",
    "throw", "try", "var", "where", "while",
))
REGEX_ADJACENT_TOKEN = re.compile(r"[A-Za-z_]\w*|[0-9`]")
REGEX_SUFFIX_KEYWORDS = frozenset(("as", "else", "in", "is", "where"))
SWIFT_CANDIDATE = re.compile(r"\b(?:strings|L10n|L|translate)\b")
SWIFT_INTERESTING_WORDS = frozenset(("let", "var", "translate", "strings", "L10n", "L"))
POTENTIAL_PARAMETER_SHADOW = re.compile(r"\bL\s*(?::|in\b)")
CONDITION_KEYWORDS = frozenset(("guard", "if", "while"))
CONDITION_STOPS = frozenset(("{", "}", ";"))
STATEMENT_KEYWORDS = frozenset((
    "class", "default", "defer", "do", "else", "enum", "extension", "for",
    "func", "import", "init", "protocol", "repeat", "return", "struct",
    "subscript", "switch", "throw", "typealias",
))
LOOM_CALLS = {"l10n", "tr", "l10nPlural"}
METADATA = {"title", "button", "done", "cancelButton", "subtitle", "assistantTitle"}
METADATA_KEY = re.compile(r"[\w-]+(?:\.[\w-]+)+")
PBX_ID = r"[a-zA-Z0-9]{24}"
XCODE_PROJECT = "Telegram.xcodeproj/project.pbxproj"


def _string_pattern(closing: str, escape: str) -> re.Pattern[str]:
    key = (closing, escape)
    pattern = _STRING_PATTERNS.get(key)
    if pattern is None:
        pattern = re.compile(f"{re.escape(closing)}|{re.escape(escape)}")
        _STRING_PATTERNS[key] = pattern
    return pattern


def _skip_comment(source: str, start: int) -> int:
    depth = 1
    for marker in COMMENT_END.finditer(source, start + 2):
        depth += 1 if marker[0] == "/*" else -1
        if depth == 0:
            return marker.end()
    return len(source)


def _string(source: str, start: int, opening: str, loom: bool) -> Token:
    if loom and opening == '"""':
        content_start = start + 3
        if source.startswith("\r\n", content_start):
            content_start += 2
        elif source.startswith("\n", content_start):
            content_start += 1
        end = source.find('"""', content_start)
        if end == -1:
            return Token("", start, len(source), "interpolated")
        content = source[content_start:end].replace("\x01", " ").replace("\x02", " ")
        return Token(content, start, end + 3, "string")
    hashes = opening.rstrip('"')
    quotes = opening[len(hashes):]
    closing = quotes + hashes
    escape = "\\" + hashes
    if loom:
        closing, escape = '"', "\\"
    content = []
    interpolations = []
    cursor = start + len(opening)
    pattern = _string_pattern(closing, escape)
    source_len = len(source)
    while marker := pattern.search(source, cursor):
        content.append(source[cursor:marker.start()])
        cursor = marker.end()
        if marker[0] == closing:
            value = "".join(content)
            if not loom and quotes == '"""':
                if value.startswith("\r\n"):
                    value = value[2:]
                elif value.startswith("\n"):
                    value = value[1:]
                last_nl = max(value.rfind("\n"), value.rfind("\r"))
                if last_nl != -1:
                    indent = value[last_nl + 1:]
                    if indent == "" or indent.strip(" \t") == "":
                        body = value[:last_nl]
                        if body.endswith("\r"):
                            body = body[:-1]
                        if indent:
                            lines = body.split("\n")
                            body = "\n".join(
                                line[len(indent):] if line.startswith(indent) else line
                                for line in lines
                            )
                        value = body
            kind = "interpolated" if interpolations else "string"
            return Token(value, start, cursor, kind, tuple(interpolations))
        if cursor == source_len:
            break
        escaped = source[cursor]
        cursor += 1
        if escaped == "(":
            inner, cursor = _tokenize(source, cursor, loom, interpolation=True)
            interpolations.append(inner)
        elif loom and escaped not in ("n", "t"):
            content.append(escaped)
        elif escaped == "u" and source[cursor:cursor + 1] == "{":
            match = UNICODE_ESCAPE.match(source, cursor, cursor + 10)
            if match and int(match[1], 16) <= 0x10FFFF:
                content.append(chr(int(match[1], 16)))
                cursor = match.end()
            else:
                content.append(escaped)
        else:
            content.append(ESCAPE.get(escaped, escaped))
    return Token("", start, source_len, "interpolated", tuple(interpolations))


def _regex_literal_end(source: str, start: int) -> int | None:
    if start == len(source) or source[start] in " \t":
        return None
    character_classes = 0
    parentheses = 0
    index = start
    while index < len(source):
        character = source[index]
        if character == "\n":
            return None
        if character == "\\":
            index += 2
            continue
        if character == "[":
            character_classes += 1
        elif character == "]" and character_classes:
            character_classes -= 1
        elif not character_classes:
            if character == "/":
                end = index + 1
                suffix = REGEX_ADJACENT_TOKEN.match(source, end)
                if suffix and suffix[0] not in REGEX_SUFFIX_KEYWORDS:
                    return None
                return end
            if character == "(":
                parentheses += 1
            elif character == ")":
                if parentheses == 0:
                    return None
                parentheses -= 1
            elif character in " \t" and source.startswith("/", index + 1):
                return None
        index += 1
    return None


def _regex_can_start(tokens: list[Token]) -> bool:
    if not tokens:
        return True
    token = tokens[-1]
    if token.kind == "symbol":
        return token.text in REGEX_PREFIX_SYMBOLS
    return token.kind == "word" and token.text in REGEX_PREFIX_WORDS


def _tokenize(
    source: str, cursor: int = 0, loom: bool = False, interpolation: bool = False
) -> tuple[list[Token], int]:
    tokens = []
    append = tokens.append
    token_cls = Token
    token_match = TOKEN.match
    source_len = len(source)
    parentheses = int(interpolation)
    while cursor < source_len:
        match = token_match(source, cursor)
        if match is None:
            break
        start = cursor
        cursor = match.end()
        group = match.lastindex
        if group is None:
            continue
        if group == 4:
            append(token_cls(match[4], start, cursor, "word"))
        elif group == 5:
            text = match[5]
            if loom and text == "?" and source.startswith(".", cursor):
                text = "?."
                cursor += 1
            if interpolation and (text == "(" or text == ")"):
                parentheses += 1 if text == "(" else -1
                if parentheses == 0:
                    return tokens, cursor
            if text == "/" and not loom and _regex_can_start(tokens):
                end = _regex_literal_end(source, cursor)
                if end is not None:
                    append(token_cls("", start, end, "interpolated"))
                    cursor = end
                    continue
            append(token_cls(text, start, cursor, "symbol"))
        elif group == 3:
            token = _string(source, start, match[3], loom)
            append(token)
            cursor = token.end
        elif group == 1:
            if loom:
                end = source.find("*/", cursor)
                cursor = source_len if end == -1 else end + 2
            else:
                cursor = _skip_comment(source, start)
        elif group == 2:
            text = match[2]
            if not loom:
                end = source.find("/" + text[:-1], cursor)
                cursor = source_len if end == -1 else end + len(text)
                append(token_cls("", start, cursor, "interpolated"))
            else:
                append(token_cls(text, start, cursor, "symbol"))
    return tokens, cursor


def swift_code_tokens(source: str) -> Iterator[Token]:
    def walk(tokens: list[Token]) -> Iterator[Token]:
        for token in tokens:
            if token.kind in ("word", "symbol"):
                yield token
            for expression in token.interpolation:
                yield from walk(expression)

    return walk(_tokenize(source)[0])


def loom_token_groups(source: str) -> Iterator[list[Token]]:
    def walk(tokens: list[Token]) -> Iterator[list[Token]]:
        yield tokens
        for token in tokens:
            for expression in token.interpolation:
                yield from walk(expression)

    return walk(_tokenize(source, loom=True)[0])


def comment_starts(source: str, loom: bool = False) -> Iterator[tuple[int, str]]:
    end = 0
    line = 1
    for token in [*_tokenize(source, loom=loom)[0], Token("", len(source), len(source), "symbol")]:
        for text in source[end:token.start].split("\n"):
            if text.strip():
                yield line, text.strip()
            line += 1
        line += source.count("\n", token.start, token.end) - 1
        end = token.end


def _balanced(tokens: list[Token]) -> dict[int, int]:
    stack = []
    closing = {}
    for index, token in enumerate(tokens):
        if token.kind != "symbol":
            continue
        if token.text in OPEN_TO_CLOSE:
            stack.append(index)
        elif token.text in CLOSE and stack and OPEN_TO_CLOSE[tokens[stack[-1]].text] == token.text:
            closing[stack.pop()] = index
    return closing


def _split(
    tokens: list[Token], begin: int, end: int, balanced: dict[int, int], separator: str = ","
) -> list[tuple[int, int]]:
    ranges = []
    start = begin
    index = begin
    while index < end:
        if index in balanced:
            index = balanced[index] + 1
        elif tokens[index].kind == "symbol" and tokens[index].text == separator:
            ranges.append((start, index))
            index += 1
            start = index
        else:
            index += 1
    if start != end:
        ranges.append((start, end))
    return ranges


def _words(tokens: list[Token], start: int, *expected: str) -> bool:
    count = len(expected)
    if start < 0 or start + count > len(tokens):
        return False
    for offset in range(count):
        token = tokens[start + offset]
        if token.text != expected[offset] or (token.kind != "word" and token.kind != "symbol"):
            return False
    return True


def _target_sources(
    swift_dir: Path, swift_paths: list[Path], loom_paths: list[Path], excluded: list[Path],
    generated_output: Path | None = None,
) -> tuple[Path, ...]:
    found = set()
    for paths, suffix in [(swift_paths, ".swift"), (loom_paths, ".loom")]:
        for source in paths:
            candidates = source.rglob(f"*{suffix}") if source.is_dir() else (source,)
            for candidate in candidates:
                if (
                    candidate.suffix != suffix
                    or not candidate.is_file()
                    or candidate.name == "Package.swift"
                    or (generated_output is not None and candidate.resolve() == generated_output.resolve())
                    or candidate.name.endswith((".mock.loom", ".test.loom"))
                    or any(part.startswith(".") for part in candidate.relative_to(swift_dir).parts)
                    or any(candidate == path or path in candidate.parents for path in excluded)
                ):
                    continue
                found.add(candidate)
    return tuple(sorted(found))


def _manifest_targets(manifest: Path) -> list[Target]:
    tokens, _ = _tokenize(manifest.read_text(encoding="utf-8"))
    balanced = _balanced(tokens)
    declared = {"target", "testTarget", "executableTarget"}
    package_dir = manifest.parent
    targets = []
    for index, token in enumerate(tokens):
        if token.kind != "word" or token.text not in declared or index == 0:
            continue
        if not _words(tokens, index - 1, ".", token.text, "(") or index + 1 not in balanced:
            continue
        fields = {}
        for start, end in _split(tokens, index + 2, balanced[index + 1], balanced):
            if start + 2 < end and _words(tokens, start + 1, ":"):
                fields[tokens[start].text] = tokens[start + 2:end]
        name = fields.get("name", [])
        if "condition" in fields or len(name) != 1 or name[0].kind != "string":
            continue
        name = name[0].text
        if path := fields.get("path"):
            if len(path) != 1 or path[0].kind != "string":
                continue
            swift_dir = package_dir / path[0].text
        else:
            subdirectory = "Tests" if token.text == "testTarget" else "Sources"
            base_dir = package_dir / subdirectory
            swift_dir = base_dir / name
            if not swift_dir.is_dir() and any(base_dir.glob("*.swift")):
                swift_dir = base_dir
        if not swift_dir.is_dir():
            continue
        explicit_sources = "sources" in fields
        swift_paths = (
            [swift_dir / item.text for item in fields["sources"] if item.kind == "string"]
            if explicit_sources else [swift_dir]
        )
        excluded = [swift_dir / item.text for item in fields.get("exclude", []) if item.kind == "string"]
        resources = fields.get("resources", [])
        loom_paths = [
            swift_dir / item.text for position, item in enumerate(resources)
            if item.kind == "string" and position >= 3 and
            any(_words(resources, position - 3, ".", action, "(") for action in ("copy", "process"))
        ]
        if any(item.kind == "string" and item.text == "LoomScreensPlugin" for item in fields.get("plugins", [])):
            loom_paths.append(swift_dir / "Loom")
            excluded = [path for path in excluded if path != swift_dir / "Loom"]
        sources = _target_sources(swift_dir, swift_paths, loom_paths, excluded, swift_dir / f"Strings+{name}.swift")
        if sources:
            targets.append(Target(name, swift_dir, sources, package_dir, manifest, explicit_sources))
    merged = {}
    for target in targets:
        key = (target.name, target.swift_dir)
        if other := merged.get(key):
            target = replace(
                other, sources=tuple(sorted(set(other.sources) | set(target.sources))),
                explicit_sources=other.explicit_sources and target.explicit_sources,
            )
        merged[key] = target
    return list(merged.values())


def _pbx_field(body: str, name: str) -> str | None:
    match = re.search(rf"\b{re.escape(name)} = ([^;\n]+);", body)
    if match:
        value = match[1].split(" /*", 1)[0]
        return json.loads(value) if value.startswith('"') else value
    return None


def _pbx_list(body: str, name: str) -> list[str]:
    match = re.search(rf"\b{re.escape(name)} = \((.*?)\);", body, re.DOTALL)
    if match:
        return re.findall(rf"^\s*({PBX_ID})\b", match[1], re.MULTILINE)
    return []


class _PbxObjects(dict):
    def __missing__(self, identifier):
        raise ValueError(f"{XCODE_PROJECT}: no object {identifier}")


def _xcode_sources(root: Path) -> dict[str, list[Path]]:
    project = root / XCODE_PROJECT
    if not project.is_file():
        return {}
    text = project.read_text(encoding="utf-8")
    object_pattern = re.compile(rf"^\t\t({PBX_ID})(?: /\*[^\n]*?\*/)? = \{{", re.MULTILINE)
    matches = list(object_pattern.finditer(text))
    object_ends = [match.start() for match in matches[1:]] + [len(text)]
    objects = _PbxObjects((match[1], text[match.end():end]) for match, end in zip(matches, object_ends))
    groups = {
        child: parent
        for parent, body in objects.items()
        if _pbx_field(body, "isa") == "PBXGroup"
        for child in _pbx_list(body, "children")
    }

    def file_path(identifier):
        seen = set()
        parts = []
        while identifier not in seen:
            seen.add(identifier)
            body = objects[identifier]
            parts.append(_pbx_field(body, "path") or ".")
            source_tree = _pbx_field(body, "sourceTree")
            if source_tree not in ("<group>", "SOURCE_ROOT"):
                return None
            if source_tree == "SOURCE_ROOT" or identifier not in groups:
                return root.joinpath(*reversed(parts))
            identifier = groups[identifier]
        raise ValueError(f"{XCODE_PROJECT}: group cycle at {identifier}")

    sources = {}
    for body in objects.values():
        if _pbx_field(body, "isa") != "PBXNativeTarget":
            continue
        name = _pbx_field(body, "name")
        if name not in ("Telegram", "TelegramShare"):
            continue
        generated = root / ("Telegram-Mac" if name == "Telegram" else "TelegramShare") / f"Strings+{name}.swift"
        sources[name] = []
        for phase in _pbx_list(body, "buildPhases"):
            if _pbx_field(objects[phase], "isa") != "PBXSourcesBuildPhase":
                continue
            for build_file in _pbx_list(objects[phase], "files"):
                if file_ref := _pbx_field(objects[build_file], "fileRef"):
                    path = file_path(file_ref)
                    if path is not None and path.suffix == ".swift" and path.is_file() and path.resolve() != generated.resolve():
                        sources[name].append(path)
    return sources


def find_targets(root: Path) -> list[Target]:
    root = Path(root).resolve()
    packages = root / "packages"
    manifests = sorted(path for path in packages.glob("*/Package.swift") if path.parent != packages / "Loom")
    manifests += sorted((root / "tools/agent-harness/Packages").glob("*/Package.swift"))
    targets = [target for manifest in manifests for target in _manifest_targets(manifest)]
    project_sources = _xcode_sources(root)
    for name, relative in (("Telegram", "Telegram-Mac"), ("TelegramShare", "TelegramShare")):
        directory = root / relative
        if name in project_sources:
            loom_sources = _target_sources(directory, [], [directory], [])
            sources = tuple(sorted(set(project_sources[name]) | set(loom_sources)))
        else:
            sources = _target_sources(directory, [directory], [directory], [], directory / f"Strings+{name}.swift")
        if sources:
            targets.append(Target(name, directory, sources, directory))
    return sorted(targets, key=lambda target: (target.package_dir, target.name))


def _static_keys(
    tokens: list[Token], start: int, end: int, balanced: dict[int, int],
    aliases: dict[str, list[tuple[str, Token]]] | None = None,
) -> list[tuple[str, Token]]:
    while start < end and _words(tokens, start, "(") and balanced.get(start) == end - 1:
        start, end = start + 1, end - 1
    if start == end:
        return []
    if end == start + 1 and tokens[start].kind == "string":
        token = tokens[start]
        return [(token.text, token)]
    if end == start + 1 and tokens[start].kind == "word" and aliases:
        return aliases.get(tokens[start].text, [])
    question = _split(tokens, start, end, balanced, "?")
    if len(question) > 1:
        def is_ternary_question(index: int) -> bool:
            if not _words(tokens, index, "?"):
                return False
            return not (
                index + 1 < end
                and _words(tokens, index + 1, ".")
                and tokens[index].end == tokens[index + 1].start
            )

        first_question = None
        cursor = start
        while cursor < end:
            if cursor in balanced:
                cursor = balanced[cursor] + 1
                continue
            if is_ternary_question(cursor):
                first_question = cursor
                break
            cursor += 1
        if first_question is not None:
            cursor = first_question + 1
            debt = 1
            while cursor < end:
                if cursor in balanced:
                    cursor = balanced[cursor] + 1
                    continue
                if is_ternary_question(cursor):
                    debt += 1
                elif _words(tokens, cursor, ":"):
                    debt -= 1
                    if debt == 0:
                        return (
                            _static_keys(tokens, first_question + 1, cursor, balanced, aliases)
                            + _static_keys(tokens, cursor + 1, end, balanced, aliases)
                        )
                cursor += 1
    coalescing = _split(tokens, start, end, balanced, "??")
    if len(coalescing) > 1:
        return [part for first, last in coalescing for part in _static_keys(tokens, first, last, balanced, aliases)]
    addition = _split(tokens, start, end, balanced, "+")
    if len(addition) > 1:
        parts = [_static_keys(tokens, first, last, balanced, aliases) for first, last in addition]
        choices = [i for i, part in enumerate(parts) if len(part) > 1]
        if all(parts) and len(choices) <= 1:
            choice = choices[0] if choices else 0
            prefix = "".join(part[0][0] for part in parts[:choice])
            suffix = "".join(part[0][0] for part in parts[choice + 1:])
            return [(prefix + key + suffix, token) for key, token in parts[choice]]
    if _words(tokens, start, "[") and (record_end := balanced.get(start)) is not None:
        if _words(tokens, record_end + 1, "[") and balanced.get(record_end + 1) == end - 1:
            pairs = _split(tokens, start + 1, record_end, balanced)
            values = []
            for first, last in pairs:
                fields = _split(tokens, first, last, balanced, ":")
                if len(fields) >= 2:
                    values.extend(_static_keys(tokens, fields[1][0], last, balanced, aliases))
            return values
    return []


def _declaration_line(
    source: str, tokens: list[Token], begin: int, end: int
) -> tuple[int, int] | None:
    start = source.rfind("\n", 0, tokens[begin].start) + 1
    stop = source.find("\n", tokens[end - 1].end)
    stop = len(source) if stop == -1 else stop + 1
    statement_start, statement_end = tokens[begin].start, tokens[end - 1].end
    leading = source[start:statement_start]
    trailing = source[statement_end:stop]
    if not leading.strip() and not trailing.strip():
        return start, stop
    if trailing.lstrip().startswith(";"):
        return statement_start, statement_end + trailing.index(";") + 1
    if not leading.strip() and trailing.lstrip().startswith("//"):
        return statement_start, statement_end + (len(trailing) - len(trailing.lstrip()))
    return None


def _line_starts(source: str) -> list[int]:
    return [0, *(match.end() for match in re.finditer(r"\r\n|\r|\n", source))]


def _conditional_binding(tokens: list[Token], index: int) -> str | None:
    position = index - 1
    if position < 0:
        return None
    if _words(tokens, position, "case"):
        position -= 1
    if position < 0:
        return None
    token = tokens[position]
    if token.kind == "word" and token.text in CONDITION_KEYWORDS:
        return token.text
    if token.kind != "symbol" or token.text not in (",", "(", "["):
        return None
    depth = 0
    for position in range(position - 1, -1, -1):
        token = tokens[position]
        if token.kind == "symbol":
            if token.text in (")", "]"):
                depth += 1
            elif token.text in ("(", "["):
                if depth == 0:
                    return None
                depth -= 1
            elif depth == 0 and token.text in CONDITION_STOPS:
                return None
        elif token.kind == "word" and depth == 0:
            if token.text in CONDITION_KEYWORDS:
                return token.text
            if token.text in STATEMENT_KEYWORDS:
                return None
    return None


def _conditional_binding_end(tokens: list[Token], index: int, balanced: dict[int, int]) -> int:
    while index < len(tokens):
        if _words(tokens, index, ",") or (_words(tokens, index, "{") and not _words(tokens, index - 1, "=")):
            break
        if _words(tokens, index, "}") or _words(tokens, index, ";"):
            break
        index = balanced.get(index, index) + 1
    return index


def _closure_l_scope(
    tokens: list[Token], opening: int, balanced: dict[int, int], in_loop_sequence: bool
) -> tuple[int, bool] | None:
    def is_local_l(index):
        return _words(tokens, index, "L") or (in_loop_sequence and _words(tokens, index, "`L`"))

    start = opening + 1
    shadow_start = opening
    if in_loop_sequence:
        while _words(tokens, start, "@") and start + 1 < len(tokens) and tokens[start + 1].kind == "word":
            start += 2
    found = False
    if _words(tokens, start, "[") and start in balanced:
        if in_loop_sequence:
            shadow_start = balanced[start]
            for begin, end in _split(tokens, start + 1, shadow_start, balanced):
                if begin == end:
                    continue
                _, name_end = _split(tokens, begin, end, balanced, "=")[0]
                if is_local_l(name_end - 1):
                    found = True
                    break
        start = balanced[start] + 1
    if _words(tokens, start, "(") and start in balanced:
        closing = balanced[start]
        if not in_loop_sequence and not _words(tokens, closing + 1, "in"):
            return None
        for begin, end in _split(tokens, start + 1, closing, balanced):
            if begin == end:
                continue
            _, name_end = _split(tokens, begin, end, balanced, ":")[0]
            if name_end != begin + 1 and (not in_loop_sequence or name_end == end):
                continue
            if is_local_l(name_end - 1):
                found = True
                break
        start = closing + 1
    else:
        while start < len(tokens) and tokens[start].kind == "word" and tokens[start].text != "in":
            found = found or is_local_l(start)
            start += 1
            if not _words(tokens, start, ","):
                break
            start += 1
    if not found and shadow_start == opening:
        return None
    if _words(tokens, start, "in"):
        return shadow_start, found
    if not in_loop_sequence:
        return None
    if _words(tokens, start, "async"):
        start += 1
    if _words(tokens, start, "throws"):
        start += 1
        if _words(tokens, start, "(") and start in balanced:
            start = balanced[start] + 1
    if _words(tokens, start, "-", ">"):
        start += 2
        while start < len(tokens) and tokens[start].text not in ("in", "{", "}", ";"):
            start = balanced.get(start, start) + 1
    return (shadow_start, found) if _words(tokens, start, "in") else None


def _loop_header_closure(
    source: str, tokens: list[Token], start: int, opening: int, balanced: dict[int, int]
) -> bool:
    closing = balanced.get(opening)
    if closing is None or closing + 1 >= len(tokens):
        return False

    def statement_ends_after(index):
        if index + 1 == len(tokens):
            return True
        following = tokens[index + 1]
        if following.kind == "symbol" and (following.text in CLOSE or following.text in (";", ",")):
            return True
        gap = source[tokens[index].end:following.start]
        return "\r" in gap or "\n" in gap

    if _words(tokens, closing + 1, "where"):
        return True
    if _words(tokens, closing + 1, "{"):
        previous = tokens[opening - 1]
        if previous.kind in ("string", "interpolated") or previous.text in ("true", "false", "nil", "}"):
            return False
        if re.search(r"(?<![\w.])\d\w*(?:\.\d\w*)?$", source[tokens[start].start:previous.end]):
            return False
        end = balanced.get(closing + 1)
        return end is not None and statement_ends_after(end)
    if statement_ends_after(closing):
        return False
    following = tokens[closing + 1]
    return following.kind == "symbol" or _words(tokens, closing + 1, "as") or _words(tokens, closing + 1, "is")


def _pattern_binds_l(tokens: list[Token], start: int, end: int, balanced: dict[int, int]) -> bool:
    if start == end:
        return _words(tokens, start, "L")
    return any(
        _words(tokens, begin, "L") and stop == begin + 1
        for begin, stop in _split(tokens, start + 1, end, balanced)
    )


def _switch_labels(tokens: list[Token], index: int, balanced: dict[int, int]) -> Iterator[int]:
    opening = index + 1
    while opening < len(tokens) and not _words(tokens, opening, "{"):
        opening = balanced.get(opening, opening) + 1
    end = balanced.get(opening, opening)
    position = opening + 1
    while position < end:
        if _words(tokens, position, "default", ":") and not _words(tokens, position - 1, "."):
            yield position
        elif _words(tokens, position, "case"):
            previous = tokens[position - 1]
            if previous.kind not in ("word", "symbol") or previous.text not in (
                "if", "guard", "while", "for", "await", ",", "."
            ):
                yield position
        position = balanced.get(position, position) + 1


def _case_pattern_shadow(tokens: list[Token], index: int) -> int | None:
    grouped = _words(tokens, index + 1, "let") or _words(tokens, index + 1, "var")
    depth = 0
    binds_l = False
    for position in range(index + 1, len(tokens)):
        token = tokens[position]
        if token.kind not in ("word", "symbol"):
            continue
        if token.text in ("(", ")"):
            depth += 1 if token.text == "(" else -1
        elif depth == 0 and token.text in (":", "where", "}"):
            return position if binds_l else None
        elif token.text == "L":
            previous = tokens[position - 1].text
            if previous in ("let", "var"):
                binds_l = True
            elif grouped and depth and previous in ("(", ",", ":"):
                if not _words(tokens, position + 1, ":") and not _words(tokens, position + 1, "."):
                    binds_l = True
    return None


def _loop_local_l_start(source: str, tokens: list[Token], start: int, balanced: dict[int, int]) -> int | None:
    def ends_initializer(index):
        last = index - 1
        gap = source[tokens[last].end:tokens[index].start]
        if ("\n" not in gap and "\r" not in gap) or _words(tokens, index, "."):
            return False
        while tokens[last].kind == "symbol" and tokens[last].text not in CLOSE and not tokens[last].text.isdecimal():
            if last == initializer or tokens[last].text in (".", ",", ":") or tokens[last - 1].end != tokens[last].start:
                return False
            last -= 1
        return not (_words(tokens, last, "try") or _words(tokens, last, "as"))

    initializer = None
    index = start
    while index < len(tokens):
        token = tokens[index]
        if token.kind == "symbol" and token.text in ("}", ";"):
            break
        if token.kind == "word" and token.text in ("let", "var", "return", "if", "guard", "while", "for"):
            break
        if initializer is not None and index > initializer and ends_initializer(index):
            break
        end = balanced.get(index, index)
        if (index == start or _words(tokens, index - 1, ",")) and (token.kind == "word" or _words(tokens, index, "(")):
            equal = end + 1
            if _words(tokens, equal, ":"):
                while equal < len(tokens) and tokens[equal].text not in ("=", ";", "{", "}"):
                    equal = balanced.get(equal, equal) + 1
            if _words(tokens, equal, "="):
                if initializer is not None:
                    break
                if _pattern_binds_l(tokens, index, end, balanced):
                    initializer = equal + 1
                    index = initializer
                    continue
        index = end + 1
    return index if initializer is not None else None


def _loop_l_scope(
    source: str, tokens: list[Token], index: int, balanced: dict[int, int]
) -> tuple[int, int, int] | None:
    start = index + 1
    pattern_end = balanced.get(start, start)
    if not _words(tokens, pattern_end + 1, "in") or not _pattern_binds_l(tokens, start, pattern_end, balanced):
        return None
    body = pattern_end + 2
    where = None
    while body < len(tokens):
        if _words(tokens, body, "{") and not _loop_header_closure(source, tokens, pattern_end + 2, body, balanced):
            return pattern_end, where or body, body
        if _words(tokens, body, "}") or _words(tokens, body, ";"):
            break
        if _words(tokens, body, "where") and not _words(tokens, body - 1, "."):
            where = body
        body = balanced.get(body, body) + 1
    return None


def _parameter_shadows(tokens: list[Token], balanced: dict[int, int]) -> set[int]:
    bodies = set()
    signature_stops = {"{", "}", "=", "func", "init", "subscript"}
    for index, token in enumerate(tokens):
        if token.kind != "word" or token.text not in ("func", "init", "subscript"):
            continue
        opening = index + 1
        while opening < len(tokens) and tokens[opening].text not in signature_stops | {"("}:
            opening += 1
        if not _words(tokens, opening, "(") or opening not in balanced:
            continue
        closing = balanced[opening]
        parameters = _split(tokens, opening + 1, closing, balanced)
        if not any(
            _words(tokens, start, "L", ":") or _words(tokens, start + 1, "L", ":")
            for start, _ in parameters
        ):
            continue
        body = closing + 1
        while body < len(tokens) and tokens[body].text not in signature_stops:
            body = balanced.get(body, body) + 1
        if _words(tokens, body, "{"):
            bodies.add(body)
    return bodies


def scan_source(path: Path, source: str) -> list[Reference]:
    loom = path.suffix == ".loom"
    if loom and not any(name in source for name in (*LOOM_CALLS, *METADATA)):
        return []
    if not loom and not SWIFT_CANDIDATE.search(source):
        return []
    starts = _line_starts(source)
    tokens, _ = _tokenize(source, loom=loom)
    references: list[Reference] = []
    shadowed_l = object()

    def record(key, kind, token, end=None, argument_begins=(), alias_declaration=None, required=True):
        if key:
            references.append(Reference(
                path, bisect_right(starts, token.start), key, kind, token.start,
                token.end if end is None else end, argument_begins, alias_declaration, required
            ))

    def visit(tokens, inherited_aliases, in_loop_sequence=False, in_loop_capture=False):
        balanced = _balanced(tokens)
        scopes = [inherited_aliases.copy()]
        conditional_shadows = []
        conditional_starts = {}
        switch_labels = set()
        case_shadow = None
        loop_pattern_end = -1
        sequence_end = len(tokens) if in_loop_sequence else 0
        capture_end = len(tokens) if in_loop_capture else 0
        local_starts = set()
        loop_starts = set()
        loop_bodies = set()
        brace_depth = 0
        parameter_shadows = set()
        if not loom and POTENTIAL_PARAMETER_SHADOW.search(source):
            parameter_shadows = _parameter_shadows(tokens, balanced)

        def loom_binding_keys(start):
            end = start
            while end < len(tokens):
                current = tokens[end]
                if current.kind == "symbol" and current.text in (";", "}"):
                    break
                previous = tokens[end - 1]
                if end > start and "\n" in source[previous.end:current.start]:
                    if not any(t.kind == "symbol" and t.text in ("?", ":", "??", "+") for t in (previous, current)):
                        break
                end = balanced.get(end, end) + 1
            return _static_keys(tokens, start, end, balanced, scopes[-1])

        interesting = SWIFT_INTERESTING_WORDS
        tokens_len = len(tokens)
        for index, token in enumerate(tokens):
            if index in local_starts:
                scopes[-1]["L"] = shadowed_l
            if index in loop_starts:
                scopes.append(dict(scopes[-1], L=shadowed_l))
            kind = token.kind
            if index == case_shadow:
                scopes[-1]["L"] = shadowed_l
            if kind == "symbol":
                text = token.text
                if index in conditional_starts:
                    conditional_shadows.append((brace_depth, scopes[-1].get("L"), conditional_starts[index]))
                    scopes[-1]["L"] = shadowed_l
                if text == "{":
                    if index not in loop_bodies:
                        scopes.append(scopes[-1].copy())
                    brace_depth += 1
                    while conditional_shadows and conditional_shadows[-1][0] == brace_depth - 1:
                        _, previous, condition = conditional_shadows[-1]
                        if condition == "guard" and not _words(tokens, index - 1, "else"):
                            break
                        conditional_shadows.pop()
                        # A guard keeps the binding after the statement. Its else body sees the outer L.
                        restored = scopes[-1] if condition == "guard" else scopes[-2]
                        if previous is None:
                            restored.pop("L", None)
                        else:
                            restored["L"] = previous
                    if loom:
                        if _words(tokens, index + 1, "L", "in"):
                            scopes[-1]["L"] = shadowed_l
                    elif index >= capture_end:
                        closure = _closure_l_scope(tokens, index, balanced, index < sequence_end)
                        if closure is not None:
                            shadow_start, binds_l = closure
                            if shadow_start > index:
                                capture_end = shadow_start
                            if binds_l:
                                parameter_shadows.add(shadow_start)
                elif text == "}" and len(scopes) > 1:
                    while conditional_shadows and conditional_shadows[-1][0] >= brace_depth:
                        conditional_shadows.pop()
                    scopes.pop()
                    brace_depth -= 1
                if index in parameter_shadows:
                    scopes[-1]["L"] = shadowed_l
                continue
            if kind != "word":
                if token.interpolation:
                    for interpolation in token.interpolation:
                        visit(interpolation, scopes[-1], index < sequence_end, index < capture_end)
                continue
            text = token.text
            if loom:
                if (text == "let" or text == "var") and index + 2 < tokens_len:
                    name = tokens[index + 1].text
                    scopes[-1].pop(name, None)
                    if text == "let" and _words(tokens, index + 2, "="):
                        if keys := loom_binding_keys(index + 3):
                            scopes[-1][name] = list(dict.fromkeys(keys))
                if text in LOOM_CALLS:
                    qualified = _words(tokens, index - 1, ".") or _words(tokens, index - 1, "?.")
                    if not qualified and _words(tokens, index + 1, "(") and index + 1 in balanced:
                        arguments = _split(tokens, index + 2, balanced[index + 1], balanced)
                        if arguments:
                            for key, location in _static_keys(tokens, *arguments[0], balanced, scopes[-1]):
                                catalog_key = key + "_other" if text == "l10nPlural" and not key.endswith("_other") else key
                                record(catalog_key, "key", location)
                if brace_depth == 0 and (text == "title" or text == "meta"):
                    value_index = None
                    if text == "title" and source[starts[bisect_right(starts, token.start) - 1]:token.start].strip() == "":
                        value_index = index + 1
                    if text == "meta" and index + 3 < tokens_len and tokens[index + 1].text in METADATA and _words(tokens, index + 2, "="):
                        value_index = index + 3
                    if value_index is not None and value_index < tokens_len:
                        value = tokens[value_index]
                        if value.kind == "string" and METADATA_KEY.fullmatch(value.text):
                            record(value.text, "key", value, required=not value.text.startswith("Telegram."))
                continue
            if text == "switch":
                switch_labels.update(_switch_labels(tokens, index, balanced))
            if index in switch_labels:
                scopes[-1] = scopes[-2].copy()
                case_shadow = _case_pattern_shadow(tokens, index)
            scope = scopes[-1]
            if text == "for" and (loop := _loop_l_scope(source, tokens, index, balanced)):
                loop_pattern_end, start, body = loop
                sequence_end = max(sequence_end, start)
                loop_starts.add(start)
                loop_bodies.add(body)
                continue
            if text == "L" and index <= loop_pattern_end:
                continue
            if text not in interesting and text not in scope:
                continue
            if (text == "let" or text == "var") and index + 1 < tokens_len:
                alias = tokens[index + 1].text
                in_case_pattern = case_shadow is not None and index < case_shadow
                if alias == "L" and in_case_pattern:
                    continue
                in_sequence = capture_end <= index < sequence_end and not in_case_pattern
                condition = _conditional_binding(tokens, index) if alias == "L" or in_sequence else None
                if alias == "L" and condition:
                    conditional_starts[_conditional_binding_end(tokens, index + 2, balanced)] = condition
                    continue
                if _words(tokens, index + 2, "="):
                    value = index + 3
                    if _words(tokens, value, "Localization", "."):
                        value += 2
                    if (
                        (_words(tokens, value, "strings", "(", ")") or _words(tokens, value, "L10n", ".", "self"))
                        and not _words(tokens, value + 3, ".")
                    ):
                        declaration = _declaration_line(source, tokens, index, value + 3)
                        if declaration is not None:
                            if text == "var":
                                line = bisect_right(starts, token.start)
                                raise ValueError(f"{path}:{line}: use an immutable localization metatype before migrating")
                            scope[alias] = declaration
                            continue
                local_start = _loop_local_l_start(source, tokens, index + 1, balanced) if in_sequence and not condition else None
                if local_start is not None:
                    local_starts.add(local_start)
                if alias != "L":
                    scope.pop(alias, None)
                elif local_start is None:
                    scope[alias] = shadowed_l
            alias_declaration = scope.get(text)
            if alias_declaration is shadowed_l:
                continue
            if text == "L" and (_words(tokens, index - 1, "let") or _words(tokens, index - 1, "var")):
                continue
            if alias_declaration is not None and alias_declaration[0] <= token.start < alias_declaration[1]:
                continue
            qualified = index >= 2 and _words(tokens, index - 2, "Localization", ".")
            if index >= 1 and _words(tokens, index - 1, ".") and not qualified:
                continue
            begins_at = index - 2 if qualified and text in ("strings", "L10n", "translate") else index
            if text == "translate" and _words(tokens, index + 1, "(", "key", ":") and index + 1 in balanced:
                arguments = _split(tokens, index + 4, balanced[index + 1], balanced)
                explicit_language = any(_words(tokens, start, "language", ":") for start, _ in arguments[1:])
                if arguments and not explicit_language:
                    for key, location in _static_keys(tokens, *arguments[0], balanced):
                        record(key, "key", location)
            if text == "strings" and _words(tokens, index + 1, "(", ")", "."):
                member = index + 4
            elif (text == "L10n" or text == "L" or alias_declaration is not None) and _words(tokens, index + 1, "."):
                member = index + 2
            elif alias_declaration is not None:
                line = bisect_right(starts, token.start)
                raise ValueError(f"{path}:{line}: localization metatype {text!r} escapes; replace it with individual string accesses")
            else:
                continue
            if member >= tokens_len or tokens[member].kind != "word" or tokens[member].text in ("self", "Type", "Protocol"):
                continue
            end = member + 1
            ref_kind = "typed" if text == "L" and alias_declaration is None else "legacy"
            if ref_kind == "typed":
                if not _words(tokens, end, ".") or end + 1 >= tokens_len or tokens[end + 1].kind != "word":
                    continue
                end += 2
            spelling = ".".join(item.text for item in tokens[member:end] if item.kind == "word")
            arguments = ()
            if _words(tokens, end, "(") and end in balanced:
                arguments = tuple(tokens[start].start for start, _ in _split(tokens, end + 1, balanced[end], balanced))
            record(spelling, ref_kind, tokens[begins_at], tokens[end - 1].end, arguments, alias_declaration)

    visit(tokens, {})
    return sorted(references, key=lambda reference: reference.begin)


def scan_file(path: Path) -> tuple[Path, list[Reference]]:
    return path, scan_source(path, path.read_bytes().decode("utf-8"))


def rewrite(source: str, references: list[Reference], legacy: dict) -> str:
    replacements = []
    declarations = set()
    for reference in references:
        if reference.kind != "legacy":
            continue
        entry = legacy[reference.spelling]
        span = source[reference.begin:reference.end]
        if "//" in span or "/*" in span:
            raise ValueError(f"{reference.file}:{reference.line}: move the comment outside the accessor before migrating")
        replacements.append((reference.begin, reference.end, "L." + entry.typed))
        labels = [param.label for param in entry.params]
        if any(labels) and reference.argument_begins:
            if len(labels) != len(reference.argument_begins):
                raise ValueError(f"{reference.file}:{reference.line}: could not determine the argument boundaries")
            replacements.extend((start, start, f"{label}: ") for start, label in zip(reference.argument_begins, labels) if label)
        if reference.alias_declaration is not None:
            declarations.add(reference.alias_declaration)
    replacements.extend((start, end, "") for start, end in declarations)
    for start, end, replacement in sorted(replacements, reverse=True):
        source = source[:start] + replacement + source[end:]
    return source
