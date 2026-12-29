from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import subprocess


HERE = Path(__file__).resolve().parent
RECORD = HERE / "swift-recorded.json"


def digest(path: Path) -> str:
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        while block := stream.read(1024 * 1024):
            checksum.update(block)
    return checksum.hexdigest()


def count_frames(path: Path) -> int:
    with path.open("rb") as stream:
        header = stream.read(4)
    if len(header) != 4:
        raise ValueError(f"{path.name} has no fixture count")
    return int.from_bytes(header, "little")


def compare_bytes(first: Path, second: Path) -> None:
    offset = 0
    with first.open("rb") as left, second.open("rb") as right:
        while True:
            a, b = left.read(1024 * 1024), right.read(1024 * 1024)
            if a != b:
                difference = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                raise ValueError(f"{first.name} and {second.name} differ at byte {offset + difference}")
            if not a:
                return
            offset += len(a)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--rust", required=True, type=Path)
    parser.add_argument("--swift", type=Path)
    parser.add_argument("--fixtures", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--copies", action="store_true")
    opts = parser.parse_args()
    records = json.loads(RECORD.read_text(encoding="utf-8"))["cases"]
    rust = opts.rust.resolve(strict=True)
    swift = opts.swift.resolve(strict=True) if opts.swift else None
    opts.out.mkdir(parents=True, exist_ok=True)
    for name, saved in records.items():
        source = opts.fixtures / f"{name}.input"
        reference = opts.fixtures / f"{name}.swift"
        target = opts.out / f"{name}.rust"
        if count_frames(source) != saved["count"] or digest(source) != saved["input_sha256"]:
            raise ValueError(f"{name} input differs from the record")
        subprocess.run([str(rust), "compare", str(source), str(target)], check=True)
        if count_frames(target) != saved["count"] or digest(target) != saved["output_sha256"]:
            raise ValueError(f"{name} reply differs from the Swift record")
        if reference.exists():
            compare_bytes(reference, target)
        if opts.copies:
            copied = opts.out / f"{name}.copies"
            subprocess.run([str(rust), "compare-copies", str(source), str(copied)], check=True)
            compare_bytes(target, copied)
        if swift:
            subprocess.run([str(swift), "validate", name, str(target)], check=True)
        print(f"{name}: {saved['count']} equal, {target.stat().st_size} output bytes", flush=True)


if __name__ == "__main__":
    main()
