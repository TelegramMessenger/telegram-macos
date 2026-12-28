from __future__ import annotations
from collections.abc import Iterator
import argparse
from pathlib import Path
import re
import string
import sys
import unicodedata
from urllib.parse import unquote

ESCAPE_RE = re.compile(r"\\([" + re.escape(string.punctuation) + r"])")
SCHEME_RE = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")
BACKTICK_RUN_RE = re.compile(r"`+")
INLINE_TOKEN_RE = re.compile(r"\\.|`+|!\[|[\[\]<]")
PAREN_TOKEN_RE = re.compile(r"\\.|[()]|[ \t]+")
ANGLE_TARGET_RE = re.compile(r"<((?:\\.|[^\\<>])*)>")
TARGET_PART_RE = re.compile(r"(?:\\.|[^\\()\s])+")
LINK_END_RE = re.compile(
    r"""(?:[ \t]+(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\((?:\\.|[^\\()])*\)))?[ \t]*\)"""
)
HTML_DELIMITERS = {"<!--": "-->", "<?": "?>", "<![CDATA[": "]]>", "<!": ">"}
HTML_DECLARATION_RE = re.compile(r"<![A-Z]+[ \t]")
INLINE_HTML_RE = re.compile(
    r"<[a-zA-Z][a-zA-Z0-9+.-]{1,31}:[^\s<>]*>|"
    r"<[a-zA-Z][a-zA-Z0-9-]*"
    r"""(?:[ \t]+[a-zA-Z_:][a-zA-Z0-9_:.-]*(?:[ \t]*=[ \t]*(?:"[^"]*"|'[^']*'|[^ \t"'=<>`]+))?)*"""
    r"[ \t]*/?>"
)
FENCE_RE = re.compile(r"^[ \t]{0,3}(`{3,}(?=[^`]*$)|~{3,})")
LIST_RE = re.compile(r"^(?:[-*+]|\d{1,9}[.)])(?=[ \t]|$)")
BREAK_RE = re.compile(r"^([-*_])(?:[ \t]*\1){2,}[ \t]*$")
HEADING_RE = re.compile(r"^[ \t]{0,3}(#{1,6})[ \t]+(.+?)(?:[ \t]+#+[ \t]*)?$")
SETEXT_RE = re.compile(r"^[ \t]{0,3}(=+|-+)[ \t]*$")
REF_DEF_RE = re.compile(r"^[ \t]{0,3}\[(?!\^)[^\]]+\]:[ \t]*(?:<([^<>]+)>|([^\s<>]+))")
HTML_OPEN_TAG_RE = re.compile(r"<[a-zA-Z][a-zA-Z0-9-]*(?=[ \t/>])")
HTML_ATTRIBUTE_RE = re.compile(
    r"""[ \t]+([a-zA-Z_:][a-zA-Z0-9_:.-]*)(?:[ \t]*=[ \t]*(?:"([^"]*)"|'([^']*)'|([^ \t"'=<>`]+)))?"""
)
HTML_TAG_RE = re.compile(r"<[^>]+>")


def default_files(root: Path) -> list[Path]:
    files: list[Path] = []
    agents = root / "AGENTS.md"
    if agents.is_file():
        files.append(agents)
    for base in [root / "docs", root / "packages/Loom/Sources/LoomCompiler/Docs"]:
        if base.is_dir():
            files.extend(sorted(base.rglob("*.md")))
    packages = root / "packages"
    if packages.is_dir():
        files.extend(sorted(packages.glob("*/README.md")))
    return files


def paired_parentheses(line: str) -> dict[int, int]:
    stack: list[int] = []
    pairs: dict[int, int] = {}
    for token in PAREN_TOKEN_RE.finditer(line):
        if token[0] == "(":
            stack.append(token.start())
        elif token[0] == ")" and stack:
            pairs[stack.pop()] = token.end()
        elif token[0].isspace():
            stack.clear()
    return pairs


def link_destination(
    line: str, opening: int, pairs: dict[int, int]
) -> tuple[int, str] | None:
    start = opening + 1
    while start < len(line) and line[start] in " \t":
        start += 1
    if line.startswith("<", start):
        angle = ANGLE_TARGET_RE.match(line, start)
        if not angle:
            return None
        end = angle.end()
        target = angle[1].strip()
    else:
        end = start
        while end < len(line):
            if part := TARGET_PART_RE.match(line, end):
                end = part.end()
            elif end in pairs:
                end = pairs[end]
            else:
                break
        target = line[start:end]
    tail = LINK_END_RE.match(line, end)
    return (tail.end(), target) if tail else None


def inline_html_end(line: str, start: int, unclosed: set[str]) -> int:
    for prefix, suffix in HTML_DELIMITERS.items():
        if prefix not in unclosed and line.startswith(prefix, start):
            if prefix == "<!" and not HTML_DECLARATION_RE.match(line, start):
                return start
            end = line.find(suffix, start + 2)
            if end != -1:
                return end + len(suffix)
            unclosed.add(prefix)
            return start
    tag = INLINE_HTML_RE.match(line, start)
    return tag.end() if tag else start


def inline_spans(line: str, *, anchors: set[str] | None = None) -> tuple[list[tuple[int, int]], list[tuple[int, int, str]]]:
    positions_by_width: dict[int, list[int]] = {}
    for run in BACKTICK_RUN_RE.finditer(line):
        positions_by_width.setdefault(run.end() - run.start(), []).append(run.start())
    for positions in positions_by_width.values():
        positions.reverse()

    pairs = paired_parentheses(line) if "](" in line else {}
    code: list[tuple[int, int]] = []
    links: list[tuple[int, int, str]] = []
    labels: list[tuple[int, bool]] = []
    last_link_opening = -1
    unclosed_html: set[str] = set()
    skip_until = 0
    for token in INLINE_TOKEN_RE.finditer(line):
        if token.start() < skip_until:
            continue
        if token[0] == "<":
            skip_until = inline_html_end(line, token.start(), unclosed_html)
            if anchors is not None and skip_until > token.start():
                if tag := HTML_OPEN_TAG_RE.match(line, token.start(), skip_until):
                    for attr in HTML_ATTRIBUTE_RE.finditer(line, tag.end(), skip_until):
                        anchor = attr[2] or attr[3] or attr[4]
                        if anchor and attr[1].lower() in ("id", "name"):
                            anchors.update((anchor, anchor.lower()))
        elif token[0] in ("[", "!["):
            labels.append((token.start(), token[0] == "!["))
        elif token[0] == "]" and labels:
            opening, is_image = labels.pop()
            if (
                (is_image or opening > last_link_opening)
                and line.startswith("(", token.end())
                and (destination := link_destination(line, token.end(), pairs))
            ):
                skip_until, target = destination
                links.append((token.end(), skip_until, target))
                if not is_image:
                    last_link_opening = opening
        elif token[0].startswith("`"):
            width = token.end() - token.start()
            positions = positions_by_width.get(width)
            while positions and positions[-1] <= token.start():
                positions.pop()
            if positions:
                skip_until = positions.pop() + width
                code.append((token.start(), skip_until))
    return code, links


def strip_inline_code(line: str) -> str:
    if "`" not in line:
        return line
    code, _ = inline_spans(line)
    out: list[str] = []
    start = 0
    for opening, closing in code:
        out.append(line[start:opening])
        out.append(" " * (closing - opening))
        start = closing
    out.append(line[start:])
    return "".join(out)


def leading_indent(line: str, column: int = 0) -> int:
    width = column
    for ch in line:
        if ch == " ":
            width += 1
        elif ch == "\t":
            width += 4 - (width % 4)
        else:
            break
    return width - column


def _strip_blockquotes(line: str) -> tuple[int, str]:
    depth = 0
    rest = line
    while True:
        indent = leading_indent(rest)
        if indent >= 4:
            break
        stripped = rest.lstrip(" \t")
        if not stripped.startswith(">"):
            break
        depth += 1
        rest = stripped[1:]
        if rest.startswith((" ", "\t")):
            rest = rest[1:]
    return depth, rest


def iter_markdown_lines(lines: list[str]) -> Iterator[tuple[int, str]]:
    fence_char = ""
    fence_len = 0
    fence_floor = 0
    fence_quote = 0
    code_floor = 0
    items: list[int] = []
    previous_blank = True
    for lineno, line in enumerate(lines, start=1):
        quote_depth, content = _strip_blockquotes(line)
        blank = content.strip() == ""
        indent = leading_indent(content)
        if fence_char and (quote_depth < fence_quote or (not blank and quote_depth == fence_quote and indent < fence_floor)):
            fence_char = ""
            fence_len = 0
            fence_quote = 0
        if fence_char:
            match = FENCE_RE.match(content.lstrip()) if quote_depth == fence_quote and indent < fence_floor + 4 else None
            if match:
                marker = match.group(1)
                if marker[0] == fence_char and len(marker) >= fence_len and content.strip() == marker:
                    fence_char = ""
                    fence_len = 0
                    fence_quote = 0
            previous_blank = False
            continue

        if code_floor:
            if blank or indent >= code_floor:
                previous_blank = blank
                continue
            code_floor = 0

        while items and not blank and indent < items[-1]:
            items.pop()
        floor = items[-1] if items else 0
        if previous_blank and not blank and indent >= floor + 4:
            code_floor = floor + 4
            previous_blank = False
            continue

        text = content.strip() if indent < floor + 4 else ""
        started_indented_code = False
        while (item := LIST_RE.match(text)) and not BREAK_RE.match(text):
            column = indent + item.end()
            gap = leading_indent(text[item.end():], column)
            text = text[item.end():].lstrip()
            floor = column + (gap if text and gap <= 4 else 1)
            items.append(floor)
            if gap > 4:
                code_floor = floor + 4
                started_indented_code = True
                text = ""
                break
            indent = floor
        if started_indented_code:
            previous_blank = False
            continue
        match = FENCE_RE.match(text)
        if match:
            marker = match.group(1)
            fence_char = marker[0]
            fence_len = len(marker)
            fence_floor = floor
            fence_quote = quote_depth
            previous_blank = False
            continue

        previous_blank = blank
        yield lineno, line


def github_slug(heading: str) -> str:
    pieces = []
    start = 0
    for opening, closing, _ in inline_destinations(heading):
        pieces.append(heading[start:opening])
        start = closing
    pieces.append(heading[start:])
    text = "".join(pieces)
    text = HTML_TAG_RE.sub("", text)
    text = text.replace("`", "")
    text = text.strip().lower()
    chars: list[str] = []
    for ch in text:
        if ch in (" ", "\t"):
            chars.append("-")
        elif ch in ("-", "_"):
            chars.append(ch)
        else:
            cat = unicodedata.category(ch)
            if cat[0] in ("L", "N"):
                chars.append(ch)
    return "".join(chars)


def extract_anchors(path: Path) -> set[str]:
    anchors: set[str] = set()
    counts: dict[str, int] = {}
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    prev_line = ""
    prev_lineno = 0
    for lineno, line in iter_markdown_lines(lines):
        if lineno != prev_lineno + 1:
            prev_line = ""

        if "<" in line:
            inline_spans(line, anchors=anchors)

        heading_text = None
        hm = HEADING_RE.match(line)
        if hm:
            heading_text = hm.group(2)
        elif (
            prev_line.strip()
            and not prev_line.lstrip().startswith(("#", ">"))
            and not LIST_RE.match(prev_line.lstrip())
            and not BREAK_RE.match(prev_line.lstrip())
            and SETEXT_RE.match(line)
        ):
            heading_text = prev_line.strip()

        if heading_text is not None:
            base = github_slug(heading_text)
            if base:
                slug = base
                while slug in counts:
                    counts[base] += 1
                    slug = f"{base}-{counts[base]}"
                counts[slug] = 0
                anchors.add(slug)

        prev_line = line
        prev_lineno = lineno
    return anchors


def inline_destinations(line: str) -> Iterator[tuple[int, int, str]]:
    if "](" in line:
        _, links = inline_spans(line)
        yield from links


def extract_inline_links(line: str) -> list[str]:
    return [target for _, _, target in inline_destinations(line) if target]


def iter_links(path: Path) -> list[tuple[int, str]]:
    results: list[tuple[int, str]] = []
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    for lineno, line in iter_markdown_lines(lines):
        rm = REF_DEF_RE.match(line)
        if rm:
            results.append((lineno, rm.group(1) or rm.group(2)))
            continue

        for target in extract_inline_links(line):
            results.append((lineno, target))
    return results


def main() -> int:
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description="Check relative Markdown links and #anchors.")
    parser.add_argument("paths", nargs="*", type=Path)
    args = parser.parse_args()

    if args.paths:
        files: list[Path] = []
        for p in args.paths:
            full = p if p.is_absolute() else (root / p)
            if full.is_dir():
                files.extend(sorted(full.rglob("*.md")))
            elif full.is_file():
                files.append(full)
            else:
                parser.error(f"not a file or directory: {p}")
    else:
        files = default_files(root)

    loom_docs_dir = (root / "packages/Loom/Sources/LoomCompiler/Docs").resolve()
    loom_mirror_overrides = {
        "overrides.md": root / "docs/loom/screens/files-and-overrides.md",
    }

    def resolve_target(md_file: Path, path_part: str) -> Path:
        if not path_part:
            return md_file
        if path_part.startswith("/"):
            return root / path_part.lstrip("/")
        if md_file.resolve().is_relative_to(loom_docs_dir) and path_part.startswith("../../../docs/"):
            rel = path_part[len("../../../docs/"):]
            if rel in loom_mirror_overrides:
                return loom_mirror_overrides[rel].resolve()
            return (root / "docs/loom/engine" / rel).resolve()
        return (md_file.parent / path_part).resolve()

    anchor_cache: dict[Path, set[str]] = {}
    checked_links = 0
    broken: list[tuple[Path, int, str, str]] = []

    for md_file in files:
        for lineno, raw_target in iter_links(md_file):
            target = ESCAPE_RE.sub(r"\1", raw_target)
            if not target or SCHEME_RE.match(target) or target.startswith("//"):
                continue
            checked_links += 1
            if "#" in target:
                path_part, anchor_part = target.split("#", 1)
            else:
                path_part, anchor_part = target, ""
            path_part = unquote(path_part.split("?", 1)[0])
            anchor_part = unquote(anchor_part)

            if "\x00" in path_part:
                broken.append((md_file, lineno, raw_target, "invalid path: NUL byte"))
                continue
            target_path = resolve_target(md_file, path_part)

            if not target_path.exists():
                broken.append((md_file, lineno, raw_target, "missing target"))
                continue

            if anchor_part and target_path.is_file() and target_path.suffix.lower() == ".md":
                if target_path not in anchor_cache:
                    anchor_cache[target_path] = extract_anchors(target_path)
                anchors = anchor_cache[target_path]
                if anchor_part not in anchors and anchor_part.lower() not in anchors:
                    broken.append((md_file, lineno, raw_target, f"missing anchor #{anchor_part}"))

    for md_file, lineno, raw_target, reason in broken:
        try:
            rel = md_file.relative_to(root)
        except ValueError:
            rel = md_file
        print(f"{rel}:{lineno}: {raw_target} ({reason})")

    print(f"Checked {len(files)} files, {checked_links} relative links: {len(broken)} broken")
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
