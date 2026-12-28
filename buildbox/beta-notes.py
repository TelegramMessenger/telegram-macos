import os
import re
import subprocess
import sys

MARKER = re.compile(r"^\s*changelog\s*:\s*$", re.IGNORECASE)
BULLET = re.compile(r"^\s*(?:[-*•]|\d+[.)])\s+")
TRAILER = re.compile(r"^(?:[A-Za-z][A-Za-z]*(?:-[A-Za-z]+)+|(?i:deploy)):\s")
REPLACE = re.compile(r"^Changelog-Mode:[ \t]*replace[ \t]*$", re.IGNORECASE | re.MULTILINE)
BUMP = "^Bump the build number to "
MAX_ITEMS = 40
MAX_LINE = 300
MAX_TOTAL = 4000


def entries(message):
    lines = message.splitlines()
    start = next((index for index, line in enumerate(lines) if MARKER.match(line)), None)
    if start is None:
        return []
    found = []
    heading = ""
    for raw in lines[start + 1:]:
        line = raw.strip()
        if not line or TRAILER.match(line):
            continue
        if line.endswith(":") and not BULLET.match(raw):
            heading = line[:-1].strip()[:MAX_LINE]
            continue
        text = BULLET.sub("", line).strip()
        if text:
            found.append((heading, text[:MAX_LINE]))
    return found


def render(groups):
    output = []
    total = 0
    items = 0
    for heading, texts in groups:
        if items >= MAX_ITEMS:
            break
        remaining = texts[:MAX_ITEMS - items]
        if not remaining:
            continue
        lines = ["• " + text for text in remaining]
        if heading:
            separator = "\n\n" if output else ""
            header = heading + ":"
            if total + len(separator) + len(header) + 1 + len(lines[0]) > MAX_TOTAL:
                return "\n".join(output)
            if output:
                output.append("")
            output.append(header)
            total += len(separator) + len(header)
        for line in lines:
            separator = 1 if output else 0
            if total + separator + len(line) > MAX_TOTAL:
                return "\n".join(output)
            output.append(line)
            total += separator + len(line)
            items += 1
    return "\n".join(output)


def collect(messages):
    if messages and REPLACE.search(messages[-1]):
        messages = messages[-1:]
        replacement = entries(messages[0])
        if len(replacement) == 1 and not replacement[0][0]:
            return replacement[0][1]
    groups = []
    index = {}
    seen = set()
    for message in messages:
        for heading, text in entries(message):
            key = (heading.lower(), text)
            if key in seen:
                continue
            seen.add(key)
            if heading.lower() not in index:
                index[heading.lower()] = len(groups)
                groups.append((heading, []))
            groups[index[heading.lower()]][1].append(text)
    groups.sort(key=lambda group: rank(group[0]))
    return render(groups)


def rank(heading):
    name = heading.lower()
    if not name:
        return 0
    if re.match(r"^(new|added|features?)\b", name):
        return 1
    if re.match(r"^(improve|change|update)", name):
        return 2
    if re.match(r"^fix", name):
        return 3
    return 4


def git(repository, *arguments):
    result = subprocess.run(["git", "-C", repository] + list(arguments), capture_output=True, text=True)
    return result.stdout if result.returncode == 0 else None


def published_since(repository, since, revision):
    if not since:
        return None
    base = (git(repository, "rev-parse", "--verify", "--quiet", since + "^{commit}") or "").strip()
    if not base:
        return None
    ancestor = subprocess.run(["git", "-C", repository, "merge-base", "--is-ancestor", base, revision], capture_output=True)
    return base if ancestor.returncode == 0 else None


def messages(repository, revision, since=None):
    base = published_since(repository, since, revision)
    if base:
        listed = git(repository, "log", "--reverse", "--format=%B%x00", base + ".." + revision)
        if listed is not None:
            return [message for message in listed.split("\x00") if message.strip()]
    bumps = (git(repository, "log", "--format=%H", "-n", "2", "--grep", BUMP, revision) or "").split()
    head = (git(repository, "rev-parse", revision) or "").strip()
    previous = None
    if bumps:
        previous = bumps[1] if bumps[0] == head and len(bumps) > 1 else (bumps[0] if bumps[0] != head else None)
    if previous:
        listed = git(repository, "log", "--reverse", "--format=%B%x00", previous + ".." + revision)
        if listed is not None:
            return [message for message in listed.split("\x00") if message.strip()]
    single = git(repository, "log", "-1", "--format=%B", revision)
    return [single] if single else []


def main(arguments):
    since = os.environ.get("BETA_NOTES_SINCE") or None
    if "--since" in arguments:
        index = arguments.index("--since")
        if index + 1 >= len(arguments):
            sys.stderr.write("usage: beta-notes.py <repository> [revision] [--since <published commit>]\n")
            return 64
        since = arguments[index + 1]
        arguments = arguments[:index] + arguments[index + 2:]
    if not arguments:
        sys.stderr.write("usage: beta-notes.py <repository> [revision] [--since <published commit>]\n")
        return 64
    repository = arguments[0]
    revision = arguments[1] if len(arguments) > 1 else "HEAD"
    notes = collect(messages(repository, revision, since))
    if notes:
        sys.stdout.write(notes + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
