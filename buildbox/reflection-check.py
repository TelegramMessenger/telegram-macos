import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
XCCONFIG = os.path.join(ROOT, "buildbox", "swift-optimization.xcconfig")

BLOCKING = re.compile(r"Mirror\(reflecting|(?<![\w.])dump\(|import SwiftUI|import Combine|ObservableObject|@Published|DynamicProperty|String\(reflecting: (?!type\(of)")
REVIEW = re.compile(r"String\(describing: (?!type\(of)|\bprint\(|debugPrint\(")
REVIEWED = {
    "packages/TGUIKit/Sources/ScrollableSegmentView.swift": "UIEquatable(",
}
KEYLIKE = re.compile(r"(Identifier|identifier|[kK]ey|_id_|equatable|forKey|UserDefaults|fileName|appendingPathComponent|== \")[^\n]*\\\((?![^)]*(\.rawValue|\.id\b|\.count|\.hashValue|Int\(|String\())")


def allowlisted():
    names = []
    for line in open(XCCONFIG, encoding="utf-8"):
        match = re.match(r"TELEGRAM_SWIFT_REFLECTION_(\w+)\s*=\s*none", line.strip())
        if match:
            names.append(match.group(1))
    return names


def source_dirs(target):
    candidates = []
    for package in os.listdir(os.path.join(ROOT, "packages")):
        base = os.path.join(ROOT, "packages", package)
        nested = os.path.join(base, "Sources", target)
        if os.path.isdir(nested):
            candidates.append(nested)
        elif package == target and os.path.isdir(os.path.join(base, "Sources")):
            candidates.append(os.path.join(base, "Sources"))
    if target in ("Telegram", "TelegramShare"):
        candidates.append(os.path.join(ROOT, "Telegram-Mac" if target == "Telegram" else "TelegramShare"))
    return candidates


def scan(directory):
    hits = {"blocking": [], "review": [], "keylike": []}
    for path, _, files in os.walk(directory):
        if "/Tests/" in path + "/":
            continue
        for name in files:
            if not name.endswith(".swift"):
                continue
            full = os.path.join(path, name)
            for number, line in enumerate(open(full, encoding="utf-8", errors="replace"), 1):
                text = line.strip()
                if text.startswith("//"):
                    continue
                where = f"{os.path.relpath(full, ROOT)}:{number}: {text[:160]}"
                reviewed = REVIEWED.get(os.path.relpath(full, ROOT))
                if BLOCKING.search(text) and not (reviewed and reviewed in text):
                    hits["blocking"].append(where)
                elif REVIEW.search(text):
                    hits["review"].append(where)
                elif KEYLIKE.search(text):
                    hits["keylike"].append(where)
    return hits


def main():
    verbose = "-v" in sys.argv
    failed = False
    missing = []
    for target in allowlisted():
        dirs = source_dirs(target)
        if not dirs:
            missing.append(target)
            continue
        merged = {"blocking": [], "review": [], "keylike": []}
        for directory in dirs:
            for kind, lines in scan(directory).items():
                merged[kind].extend(lines)
        if merged["blocking"]:
            failed = True
        if merged["blocking"] or merged["review"] or merged["keylike"]:
            print(f"{target}: blocking {len(merged['blocking'])}, review {len(merged['review'])}, key-like interpolations {len(merged['keylike'])}")
            shown = ["blocking", "review", "keylike"] if verbose else ["blocking"]
            for kind in shown:
                for line in merged[kind]:
                    print(f"  {kind}: {line}")
    if missing:
        print("no sources found for: " + " ".join(missing))
    sys.exit(1 if failed else 0)


main()
