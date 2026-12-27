import argparse
import os
import random
import struct
import subprocess
from pathlib import Path

crate = Path(__file__).resolve().parent
reference = r"""
import Foundation

if CommandLine.arguments.count == 2 {
    var marks = Data(count: 0x110000)
    for code in marks.indices {
        guard let scalar = Unicode.Scalar(code) else { continue }
        let letter = String(scalar)
        if (" " + letter).count == 1 {
            marks[code] = 1
            if ("&amp;" + letter).replacingOccurrences(of: "&amp;", with: "&") != "&" + letter {
                marks[code] |= 2
            }
        }
        if (letter + " ").count == 1 { marks[code] |= 4 }
    }
    try marks.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    exit(0)
}

let input = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
var output = Data()
var offset = 0
while offset < input.count {
    let count = input[offset..<(offset + 4)].reversed().reduce(0) { ($0 << 8) | Int($1) }
    offset += 4
    let preview = HTMLPreview(String(decoding: input[offset..<(offset + count)], as: UTF8.self))
    offset += count
    let text = preview.plainText.utf8
    for shift in stride(from: 0, to: 32, by: 8) {
        output.append(UInt8(truncatingIfNeeded: text.count >> shift))
    }
    output.append(contentsOf: text)
    output.append(preview.isWidget ? 1 : 0)
}
try output.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
"""


def build(out, source, record):
    suffix = ".exe" if os.name == "nt" else ""
    swift, rust = (out / (name + suffix) for name in ("reference", "compare"))
    (out / "main.swift").write_text(reference, encoding="utf-8")
    subprocess.run(["swiftc", "-O", "-whole-module-optimization", "-package-name", "HTMLBubbles",
                    "-module-cache-path", out / "modules", source, out / "main.swift", "-o", swift], check=True, cwd=out)
    subprocess.run([swift, out / "marks"], check=True)
    marks = (out / "marks").read_bytes()
    table = b"".join(struct.pack("<IB", end, flags) for end, flags in enumerate(marks)
                     if end + 1 == len(marks) or marks[end + 1] != flags)
    path = crate / "src/marks.bin"
    if record:
        path.write_bytes(table)
    elif path.read_bytes() != table:
        raise SystemExit("Swift character rules changed")
    flags = ["rustc", "--edition=2024", "-O", "-C", "overflow-checks=on", "-C", "codegen-units=2"]
    subprocess.run([*flags, "--crate-name", "telegram_html_preview", "--crate-type=lib", crate / "src/lib.rs"],
                   check=True, cwd=out)
    subprocess.run([*flags, crate / "examples/compare.rs", "--extern", "telegram_html_preview=libtelegram_html_preview.rlib",
                    "-o", rust], check=True, cwd=out)
    return swift, rust


def boundaries():
    limit = 4 << 20
    for size in (4090, 4091):
        yield b"<div class='widget" + b" " * size + b"'>"
    yield b"<div class='widget " + "é".encode() * 2045 + b"'>"
    for extra in (3, 2):
        yield b"x" * (limit - extra) + b"<b>"
    yield b"<!--" + b"x" * (limit - 11) + b"-->text and more"
    for length in (1, 2, 3):
        yield b"x" * (limit - length) + "🙂<b>".encode()
    yield b" " * limit + b"<b class='widget'>"
    yield b"\xff" + b"x" * (limit - 4) + b"abcdef"


def generated(seed, count):
    rng = random.Random(seed)
    pieces = ["<!--", "-->", "<!--a-->", "<!DOCTYPE html>", "<b>", "</p>", "<", ">", "=", "/", "'", '"',
              "<script>", "</SCRIPT >", "</scripts>", "</script x>", "<style>", "</style>", "<div ",
              "<div class='widget'>", "class", "widget", " class = ", " data-x=", "'x WIDGET y'",
              "&amp;", "&amp;lt;", "&lt;", "&quot;", "&gt;", "&#39;", "&nbsp;", "&copy;", "&amp;",
              "abc", "é", "שלום", "👋🏽", " ", "\v", "\t", "\r\n", "\u2028", "\u00a0", "\u3000",
              "\u0600", "\u0301", "\u0903", "\ufe0f", "\u200d", "\U0001f3fd", "\0",
              "\u2029", "\u0085", "\u034f", "\u05bd", "\u200c", "\U000e0061", "\U0001171e", "\u0cc0"]
    for index in range(count):
        data = bytearray("".join(rng.choices(pieces, k=rng.randrange(1, 32))).encode())
        at = rng.randrange(len(data) + 1)
        if index % 4 == 0:
            del data[at:]
        elif index % 4 == 1:
            data[at:at] = rng.randbytes(rng.randrange(1, 24))
        elif index % 4 == 2:
            del data[at:at + rng.randrange(1, 20)]
        yield bytes(data)


def answers(path):
    data = path.read_bytes()
    offset = 0
    while offset < len(data):
        size, = struct.unpack_from("<I", data, offset)
        offset += 4
        yield data[offset:offset + size], data[offset + size]
        offset += size + 1


def compare(out, programs, group, cases):
    swift, rust = programs
    inputs, expected, actual = (out / f"{group}.{ext}" for ext in ("inputs", "swift.bin", "rust.bin"))
    with inputs.open("wb") as stream:
        for case in cases:
            stream.write(struct.pack("<I", len(case)))
            stream.write(case)
    subprocess.run([swift, inputs, expected], check=True)
    with inputs.open("rb") as source, actual.open("wb") as result:
        subprocess.run([rust], stdin=source, stdout=result, check=True)
    differences = 0
    for index, (case, left, right) in enumerate(zip(cases, answers(expected), answers(actual), strict=True)):
        if left != right:
            differences += 1
            if differences <= 5:
                print(index, case[:300], "Swift", left[0][:300], left[1], "Rust", right[0][:300], right[1])
    print(f"{group}: {len(cases)} cases, {differences} differences", flush=True)
    return differences


def decode(text):
    return text.replace(r"\n", "\n").replace(r"\t", "\t").replace(r"\v", "\v").replace(r"\f", "\f").replace(r"\r", "\r")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--source", type=Path, default=crate.parents[1] / "packages/HTMLBubbles/Sources/HTMLBubblePolicy/HTMLPreview.swift")
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--count", type=int, default=20000)
    parser.add_argument("--record", action="store_true")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(exist_ok=True, parents=True)
    programs = build(out, args.source.resolve(), args.record)
    path = crate / "tests/swift.txt"
    lines = path.read_text(encoding="utf-8").split("\n")
    rows = {i: line.split("|")[0] for i, line in enumerate(lines) if line and not line.startswith("[")}
    failures = compare(out, programs, "examples", [decode(line).encode() for line in rows.values()])
    for (index, case), (text, flag) in zip(rows.items(), answers(out / "examples.swift.bin"), strict=True):
        lines[index] = f"{case}|{text.decode()}|{flag}"
    recorded = "\n".join(lines)
    if args.record:
        path.write_text(recorded, encoding="utf-8", newline="\n")
    elif recorded != path.read_text(encoding="utf-8"):
        raise SystemExit("Swift examples changed")
    failures += compare(out, programs, "limits", list(boundaries()))
    failures += compare(out, programs, "generated", list(generated(args.seed, args.count)))
    raise SystemExit(int(failures != 0))


if __name__ == "__main__":
    main()
