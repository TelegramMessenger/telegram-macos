import argparse
from html.parser import HTMLParser
from pathlib import Path
import re
import sys
import unicodedata
from typing import Optional
from urllib.parse import unquote

SCHEME_RE = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")
FENCE_RE = re.compile(r"^[ \t]{0,3}(`{3,}|~{3,})")
HEADING_RE = re.compile(r"^[ \t]{0,3}(#{1,6})[ \t]+(.+?)(?:[ \t]+#+[ \t]*)?$")
SETEXT_RE = re.compile(r"^[ \t]{0,3}(=+|-+)[ \t]*$")
REF_DEF_RE = re.compile(r"^[ \t]{0,3}\[([^\]]+)\]:[ \t]*<?([^\s>]+)>?")
INLINE_LINK_IN_HEADING_RE = re.compile(r"!?\[([^\]]*)\]\([^)]*\)")
HTML_TAG_RE = re.compile(r"<[^>]+>")


class MarkdownHTMLAnchorParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=False)
        self.anchors: set[str] = set()

    def _record(self, attrs: list[tuple[str, Optional[str]]]) -> None:
        for name, value in attrs:
            if name in ("id", "name") and value:
                self.anchors.add(value)
                self.anchors.add(value.lower())

    def handle_starttag(self, tag: str, attrs: list[tuple[str, Optional[str]]]) -> None:
        self._record(attrs)

    def handle_startendtag(self, tag: str, attrs: list[tuple[str, Optional[str]]]) -> None:
        self._record(attrs)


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
    out: list[str] = []
    i = 0
    n = len(line)
    while i < n:
        if line[i] == "`":
            j = i
            while j < n and line[j] == "`":
                j += 1
            ticks = j - i
            end = line.find("`" * ticks, j)
            if end != -1:
                out.append(" " * (end + ticks - i))
                i = end + ticks
                continue
        out.append(line[i])
        i += 1
    return "".join(out)


def github_slug(heading: str) -> str:
    text = INLINE_LINK_IN_HEADING_RE.sub(r"\1", heading)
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
    html_anchors = MarkdownHTMLAnchorParser()
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    fence_char = ""
    fence_len = 0
    prev_line = ""
    for line in lines:
        m = FENCE_RE.match(line)
        if m:
            marker = m.group(1)
            if not fence_char:
                fence_char = marker[0]
                fence_len = len(marker)
                prev_line = ""
                continue
            elif marker[0] == fence_char and len(marker) >= fence_len and line.strip() == marker:
                fence_char = ""
                fence_len = 0
                prev_line = ""
                continue
        if fence_char:
            continue

        html_anchors.feed(line + "\n")

        heading_text = None
        hm = HEADING_RE.match(line)
        if hm:
            heading_text = hm.group(2)
        elif prev_line.strip() and not prev_line.lstrip().startswith(("#", ">", "-", "*", "+")) and SETEXT_RE.match(line):
            heading_text = prev_line.strip()

        if heading_text is not None:
            base = github_slug(heading_text)
            if base:
                seen = counts.get(base, 0)
                counts[base] = seen + 1
                anchors.add(base if seen == 0 else f"{base}-{seen}")

        prev_line = line
    html_anchors.close()
    anchors.update(html_anchors.anchors)
    return anchors


def extract_inline_links(line: str) -> list[str]:
    clean = strip_inline_code(line)
    targets: list[str] = []
    i = 0
    n = len(clean)
    while i < n:
        if clean[i] == "[" and (i == 0 or clean[i - 1] != "\\"):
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
                        targets.append(clean[k + 1 : end].strip())
                        close = clean.find(")", end + 1)
                        i = close + 1 if close != -1 else end + 1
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
                    if raw:
                        target = raw.split()[0]
                        if target.startswith("<") and target.endswith(">"):
                            target = target[1:-1]
                        targets.append(target)
                    i = end + 1
                    continue
        i += 1
    return targets


def iter_links(path: Path) -> list[tuple[int, str]]:
    results: list[tuple[int, str]] = []
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    fence_char = ""
    fence_len = 0
    for lineno, line in enumerate(lines, start=1):
        m = FENCE_RE.match(line)
        if m:
            marker = m.group(1)
            if not fence_char:
                fence_char = marker[0]
                fence_len = len(marker)
                continue
            elif marker[0] == fence_char and len(marker) >= fence_len and line.strip() == marker:
                fence_char = ""
                fence_len = 0
                continue
        if fence_char:
            continue

        rm = REF_DEF_RE.match(line)
        if rm:
            results.append((lineno, rm.group(2)))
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
            if not raw_target or SCHEME_RE.match(raw_target):
                continue
            checked_links += 1
            if "#" in raw_target:
                path_part, anchor_part = raw_target.split("#", 1)
            else:
                path_part, anchor_part = raw_target, ""
            path_part = unquote(path_part.split("?", 1)[0])
            anchor_part = unquote(anchor_part)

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
