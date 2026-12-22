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
FENCE_RE = re.compile(r"^[ \t]{0,3}(`{3,}(?=[^`]*$)|~{3,})")
LIST_RE = re.compile(r"^[ \t]{0,3}(?:[-*+]|\d{1,9}[.)])(?:[ \t]|$)")
HEADING_RE = re.compile(r"^[ \t]{0,3}(#{1,6})[ \t]+(.+?)(?:[ \t]+#+[ \t]*)?$")
SETEXT_RE = re.compile(r"^[ \t]{0,3}(=+|-+)[ \t]*$")
REF_DEF_RE = re.compile(r"^[ \t]{0,3}\[[^\]]+\]:[ \t]*(?:<([^<>]+)>|([^\s<>]+))")
HTML_ID_RE = re.compile(r"""(?<!\S)(?:id|name)\s*=\s*(?:"([^"]+)"|'([^']+)')""", re.IGNORECASE)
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


def strip_inline_code(line: str) -> str:
    positions_by_width: dict[int, list[int]] = {}
    for run in BACKTICK_RUN_RE.finditer(line):
        positions_by_width.setdefault(run.end() - run.start(), []).append(run.start())
    if not positions_by_width:
        return line
    for positions in positions_by_width.values():
        positions.reverse()

    out: list[str] = []
    masked_until = 0
    for run in BACKTICK_RUN_RE.finditer(line):
        run_start = run.start()
        if run_start < masked_until:
            continue

        backslash_start = run_start
        while backslash_start > 0 and line[backslash_start - 1] == "\\":
            backslash_start -= 1
        opening_start = run_start + (run_start - backslash_start) % 2
        opening_width = run.end() - opening_start
        if opening_width == 0:
            continue

        closing_positions = positions_by_width.get(opening_width)
        if closing_positions is None:
            continue
        while closing_positions and closing_positions[-1] <= run_start:
            closing_positions.pop()
        if closing_positions:
            closing_end = closing_positions.pop() + opening_width
            out.append(line[masked_until:opening_start])
            out.append(" " * (closing_end - opening_start))
            masked_until = closing_end

    out.append(line[masked_until:])
    return "".join(out)


def leading_indent(line: str) -> int:
    width = 0
    for ch in line:
        if ch == " ":
            width += 1
        elif ch == "\t":
            width += 4 - (width % 4)
        else:
            break
    return width


def iter_markdown_lines(lines: list[str]) -> Iterator[tuple[int, str]]:
    fence_char = ""
    fence_len = 0
    indented_code = False
    list_open = False
    previous_blank = True
    for lineno, line in enumerate(lines, start=1):
        if fence_char:
            match = FENCE_RE.match(line)
            if match:
                marker = match.group(1)
                if marker[0] == fence_char and len(marker) >= fence_len and line.strip() == marker:
                    fence_char = ""
                    fence_len = 0
            previous_blank = False
            continue

        blank = line.strip() == ""
        if indented_code:
            if blank or leading_indent(line) >= 4:
                previous_blank = blank
                continue
            indented_code = False

        match = FENCE_RE.match(line)
        if match:
            marker = match.group(1)
            fence_char = marker[0]
            fence_len = len(marker)
            previous_blank = False
            continue

        if not list_open and previous_blank and not blank and leading_indent(line) >= 4:
            indented_code = True
            previous_blank = False
            continue

        if LIST_RE.match(line):
            list_open = True
        elif not blank and leading_indent(line) < 4:
            list_open = False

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

        for id_match in HTML_ID_RE.finditer(strip_inline_code(line)):
            anchor = id_match.group(1) or id_match.group(2)
            if anchor:
                anchors.add(anchor)
                anchors.add(anchor.lower())

        heading_text = None
        hm = HEADING_RE.match(line)
        if hm:
            heading_text = hm.group(2)
        elif prev_line.strip() and not prev_line.lstrip().startswith(("#", ">", "-", "*", "+")) and SETEXT_RE.match(line):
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
    clean = strip_inline_code(line)
    i = 0
    n = len(clean)
    while i < n:
        if clean[i] == "\\":
            i += 2
            continue
        if clean[i] == "[":
            depth = 1
            j = i + 1
            while j < n and depth > 0:
                if clean[j] == "\\" and j + 1 < n:
                    j += 2
                    continue
                if clean[j] == "[":
                    depth += 1
                elif clean[j] == "]":
                    depth -= 1
                j += 1
            if depth == 0 and j < n and clean[j] == "(":
                k = j + 1
                while k < n and clean[k] in (" ", "\t"):
                    k += 1
                if k < n and clean[k] == "<":
                    end = clean.find(">", k + 1)
                    if end != -1:
                        close = clean.find(")", end + 1)
                        i = close + 1 if close != -1 else end + 1
                        yield j, i, clean[k + 1 : end].strip()
                        continue
                paren_depth = 1
                end = k
                while end < n and paren_depth > 0:
                    ch = clean[end]
                    if ch == "\\" and end + 1 < n:
                        end += 2
                        continue
                    if ch == "(":
                        paren_depth += 1
                    elif ch == ")":
                        paren_depth -= 1
                        if paren_depth == 0:
                            break
                    end += 1
                if paren_depth == 0:
                    raw = clean[k:end].strip()
                    target = raw.split()[0] if raw else ""
                    yield j, end + 1, target
                    i = end + 1
                    continue
        i += 1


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
