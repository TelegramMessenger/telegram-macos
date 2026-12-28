from __future__ import annotations

import codecs
import re
from dataclasses import dataclass
from pathlib import Path


ENGLISH_CATALOG = Path("Telegram-Mac/en.lproj/Localizable.strings")
TRIVIA = re.compile(r"(?:\s+|//[^\r\n]*|/\*[\s\S]*?\*/)*")
LINE_BREAK = re.compile(r"\r\n|\r|\n")
QUOTED = re.compile(r'"(?:[^"\\]|\\[\s\S])*"')
ESCAPE = re.compile(r"\\(?:U[\da-fA-F]{4}|[0-7]{1,3}|[\s\S])")
BARE_KEY = re.compile(r"[A-Za-z0-9_$/:.\-]+")
PLACEHOLDER = re.compile(r"%%|%(?:(\d+)\$)?([@df])|%[0-9.$+*#-]*[A-Za-z@]")
ANNOTATION = re.compile(r"\bl10n-(params|accessor):[ \t]*([^\n*]+)")
IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\Z")
LEADING_WORD = re.compile(r"^[A-Z]+(?=[A-Z][a-z]|\d|$)|^[A-Z]")
KEYWORDS = frozenset("""
    Any Self Type Protocol actor as associatedtype async await break case catch class continue convenience
    default defer deinit didSet do dynamic else enum extension fallthrough false fileprivate final for func
    get guard if import in indirect infix init inout internal is isolated lazy let mutating nil nonisolated
    nonmutating open operator optional override package postfix precedencegroup prefix private protocol public
    repeat required rethrows return self set some static struct subscript super switch throws throw true try
    typealias unowned var weak where while willSet
""".split())
LEGACY_PLURAL_NAMES = frozenset({
    "ChannelMessagesActions.GiveBoosts_other",
})
LEGACY_POSITION_LAYOUTS = {
    "Chat.Service.Group.TopicCreated": ("%2$@",),
    "StorageUsage.TelegramUsage.Text.Peer": ("%2$@",),
    "ChatList.Service.VoiceChatScheduledYou": ("%2$@",),
    "Premium.Boarding.FileSize.Info": ("%2$@",),
    "Star.Purchase.PaidMedia.Success": ("%3$@",),
    "Chat.Giveaway.Message.WinnersInfo.Star_other": ("%2$@",),
    "UserTag.Info.AdminTagDesc": ("%1$@", "%1$@", "%2$@"),
    "UserTag.Info.OwnerTagDesc": ("%1$@", "%1$@", "%2$@"),
    "TranslateModal.StyleByAuthor": ("%1$@", "%1$@"),
    "AiStylePreview.AddByAuthor": ("%1$@", "%1$@"),
}


@dataclass(frozen=True)
class Parameter:
    type: str
    label: str | None


@dataclass(frozen=True)
class RawEntry:
    key: str
    value: str
    line: int
    annotations: dict[str, str]


@dataclass(frozen=True)
class Entry:
    key: str
    legacy: str
    typed: str
    params: tuple[Parameter, ...]
    raw: RawEntry


class CatalogError(ValueError):
    pass


def quoted_entry(source, start, bare_keys=False):
    key = QUOTED.match(source, start) or (BARE_KEY.match(source, start) if bare_keys else None)
    if not key:
        return None
    equals = TRIVIA.match(source, key.end()).end()
    if not source.startswith("=", equals):
        return None
    value = QUOTED.match(source, TRIVIA.match(source, equals + 1).end())
    if not value:
        return None
    semicolon = TRIVIA.match(source, value.end()).end()
    if not source.startswith(";", semicolon):
        return None
    return key[0], value[0], semicolon + 1


def read_catalog(path, bare_keys=False):
    try:
        if bare_keys:
            raw_bytes = path.read_bytes()
            if not raw_bytes.startswith((codecs.BOM_UTF16_LE, codecs.BOM_UTF16_BE)):
                raise CatalogError(f"{path}:1: expected a UTF-16 localization catalog with a BOM")
            source = raw_bytes.decode("utf-16")
        else:
            source = path.read_text(encoding="utf-16")
    except UnicodeError as error:
        raise CatalogError(f"{path}:1: expected a UTF-16 localization catalog with a BOM") from error
    result = {}
    offset = 0
    line = 1
    while offset < len(source):
        trivia = TRIVIA.match(source, offset)
        line += len(LINE_BREAK.findall(trivia.group()))
        offset = trivia.end()
        if offset == len(source):
            break
        entry = quoted_entry(source, offset, bare_keys)
        if entry is None:
            raise CatalogError(f"{path}:{line}: expected a quoted localization key and value")
        raw_key, raw_value, end = entry
        try:
            key, value = (decode_string(group[1:-1] if group.startswith('"') else group) for group in (raw_key, raw_value))
        except UnicodeDecodeError as error:
            raise CatalogError(f"{path}:{line}: unpaired UTF-16 surrogate in localization entry") from error
        annotations = dict((name, value.strip()) for name, value in ANNOTATION.findall(trivia.group()))
        if key in result:
            raise CatalogError(f"{path}:{line}: duplicate localization key {key!r} already defined on line {result[key].line}")
        result[key] = RawEntry(key, value, line, annotations)
        line += len(LINE_BREAK.findall(source, offset, end))
        offset = end
    return result


def decode_string(raw):
    def replace(match):
        value = match.group()[1:]
        if len(value) == 5 and value[0] == "U":
            return chr(int(value[1:], 16))
        if value[0] in "01234567":
            return chr(int(value, 8))
        return {"n": "\n", "r": "\r", "t": "\t", "b": "\b", "f": "\f", "v": "\v", "\n": ""}.get(value, value)

    decoded = ESCAPE.sub(replace, raw)
    return decoded.encode("utf-16", errors="surrogatepass").decode("utf-16")


def swift_name(key):
    words = re.findall(r"[A-Za-z0-9]+", key)
    if key.isupper():
        words = [word.lower() for word in words]
    joined = "".join(word[0].upper() + word[1:] for word in words)
    leading = LEADING_WORD.match(joined)
    if leading is not None:
        joined = leading.group().lower() + joined[leading.end():]
    return "_" + joined if joined[:1].isdigit() else joined


def escaped(identifier):
    return f"`{identifier}`" if identifier in KEYWORDS else identifier


def parameter_types(value, *, compatibility_key=None):
    slots = {}
    positions = []
    signature = []
    issues = []
    positioned = False
    sequential = False
    for match in PLACEHOLDER.finditer(value):
        if match.group() == "%%":
            continue
        position, specifier = match.groups()
        if specifier is None:
            issues.append(f"unsupported placeholder {match.group()!r}")
            continue
        positioned |= position is not None
        sequential |= position is None
        position = int(position) if position else len(slots) + 1
        positions.append(position)
        signature.append(match.group())
        parameter = {"@": "String", "d": "Int", "f": "Double"}[specifier]
        if position in slots and slots[position] != parameter:
            issues.append(f"placeholder {position} has inconsistent types")
        slots[position] = parameter
    if positioned and sequential:
        issues.append("mixes indexed and sequential placeholders")
    if LEGACY_POSITION_LAYOUTS.get(compatibility_key) != tuple(signature):
        if len(positions) != len(slots):
            issues.append("reuses a placeholder index, which the runtime cannot format")
        if sorted(slots) != list(range(1, len(slots) + 1)):
            issues.append("placeholder indices must start at 1 and be consecutive")
    return tuple(slots[position] for position in sorted(slots)), issues


def typed_name(raw):
    key = raw.key
    if key not in LEGACY_PLURAL_NAMES:
        key = key.removesuffix("_other")
    prefix, dot, suffix = key.partition(".")
    namespace, member = (swift_name(prefix), swift_name(suffix)) if dot else ("unscoped", swift_name(prefix))
    member = raw.annotations.get("accessor", member)
    if not IDENTIFIER.fullmatch(namespace) or not IDENTIFIER.fullmatch(member) or member == "_":
        raise CatalogError(f"invalid Swift accessor name for {raw.key!r}")
    return f"{escaped(namespace)}.{escaped(member)}"


def make_entry(raw):
    types, issues = parameter_types(raw.value, compatibility_key=raw.key)
    if raw.key.endswith("_other") and "Int" not in types:
        types = ("Int",) + types
    params = raw.annotations.get("params")
    labels = tuple(part.strip() for part in params.split(",")) if params else ("_",) * len(types)
    if len(labels) != len(types) or any(not IDENTIFIER.fullmatch(label) for label in labels):
        raise CatalogError(f"expected {len(types)} valid labels in l10n-params for {raw.key!r}")
    entry = Entry(raw.key, escaped(swift_name(raw.key)), typed_name(raw), tuple(
        Parameter(type_name, None if label == "_" else escaped(label)) for type_name, label in zip(types, labels)
    ), raw)
    return entry, issues


class Catalog:
    def __init__(self, path, raw_entries):
        self.entries = {}
        self.legacy = {}
        self.typed = {}
        self.placeholder_issues = []
        for raw in raw_entries.values():
            try:
                plural = f"{raw.key}_other"
                if plural in raw_entries and plural not in LEGACY_PLURAL_NAMES:
                    raise CatalogError(f"{raw.key!r} is also the name of the plural {plural!r}: a language pack has one entry for both, so this text needs another name")
                entry, issues = make_entry(raw)
                if entry.legacy in self.legacy:
                    previous = self.legacy[entry.legacy]
                    raise CatalogError(f"legacy accessor {entry.legacy!r} is also used by {previous.key!r}")
                if entry.typed in self.typed:
                    previous = self.typed[entry.typed]
                    raise CatalogError(f"L.{entry.typed} is also used by {previous.key!r}; set l10n-accessor")
            except CatalogError as error:
                raise CatalogError(f"{path}:{raw.line}: {error}") from error
            self.entries[entry.key] = entry
            self.legacy[entry.legacy] = entry
            self.typed[entry.typed] = entry
            self.placeholder_issues.extend(f"{path}:{raw.line}: {raw.key}: {issue}" for issue in issues)

    @classmethod
    def load(cls, path):
        return cls(path, read_catalog(path))
