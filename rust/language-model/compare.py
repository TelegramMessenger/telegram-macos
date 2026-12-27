import argparse
import os
import random
import struct
import subprocess
from pathlib import Path

crate = Path(__file__).resolve().parent
source = crate.parents[1] / "packages/PlatformServices/Sources/PlatformServices"
reference = r"""
import Foundation

let models = [LanguageModel.latin, .cyrillic, .arabic, .devanagari]
let lists = [LanguageWords.latin, LanguageWords.cyrillic, LanguageWords.arabic, LanguageWords.devanagari]
var examples = ""
for (index, group) in lists.enumerated() {
    for entry in group {
        for word in entry.words.split(separator: " ") { examples += "\(index) \(word)\n" }
    }
}
try Data(examples.utf8).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
let input = FileHandle.standardInput.readDataToEndOfFile()
var output = Data()
for line in input.split(separator: 10) {
    let parts = line.split(separator: 32, omittingEmptySubsequences: false)
    let model = models[Int(parts[0][parts[0].startIndex]) - 48]
    let words = parts.dropFirst().map { String(decoding: $0, as: UTF8.self) }
    for word in words { output.append(model.lists(word) ? 49 : 48) }
    for (code, score) in model.probabilities(of: words) {
        output.append(contentsOf: " \(code)=\(String(score.bitPattern, radix: 16))".utf8)
    }
    output.append(10)
}
FileHandle.standardOutput.write(output)
"""


def same(stored, answer):
    first, second = stored.split(), answer.split()
    if first[0] != second[0] or len(first) != len(second):
        return False
    for left, right in zip(first[1:], second[1:]):
        (language, left), (other, right) = left.split(b"="), right.split(b"=")
        left, right = (struct.unpack(">d", bytes.fromhex(bits.decode().zfill(16)))[0] for bits in (left, right))
        if language != other or abs(left - right) > left * 1e-12:
            return False
    return True


def build(out):
    suffix = ".exe" if os.name == "nt" else ""
    swift, generator, rust = (out / (name + suffix) for name in ("reference", "generate", "compare"))
    (out / "main.swift").write_text(reference, encoding="utf-8")
    files = [source / (name + ".swift") for name in ("LanguageModel", "LanguageWords", "WritingSystem", "HanCharacters")]
    subprocess.run(["swiftc", "-O", "-whole-module-optimization", "-module-cache-path", out / "modules",
                    *files, out / "main.swift", "-o", swift], cwd=out, check=True)
    flags = ["rustc", "--edition=2024", "-O", "-C", "codegen-units=2", "-C", "overflow-checks=on"]
    chars = out / "libtelegram_characters.rlib"
    model = out / "libtelegram_language_model.rlib"
    shared = ["--extern", f"telegram_characters={chars}"]
    subprocess.run([*flags, "--crate-name", "telegram_characters", "--crate-type=lib",
                    crate.parent / "characters/src/lib.rs", "-o", chars], cwd=out, check=True)
    subprocess.run([*flags, crate / "build.rs", *shared, "-o", generator], cwd=out, check=True)
    env = dict(os.environ, OUT_DIR=str(out))
    subprocess.run([generator], cwd=crate, env=env, check=True)
    subprocess.run([*flags, "--crate-name", "telegram_language_model", "--crate-type=lib",
                    crate / "src/lib.rs", *shared, "-o", model], cwd=out, env=env, check=True)
    subprocess.run([*flags, crate / "examples/compare.rs", "--extern", f"telegram_language_model={model}",
                    "-L", out, "-o", rust], cwd=out, check=True)
    return [swift, out / "words.txt"], [rust]


def generated(words, count):
    rng = random.Random(4493)
    groups = [[] for _ in range(4)]
    for line in words:
        groups[int(line[:1])].append(line[2:])
    for index in range(count):
        group = index % 4
        parts = rng.choices(groups[group], k=rng.randrange(1, 8))
        if index % 3 == 0:
            parts.append(rng.randbytes(rng.randrange(1, 20)).replace(b"\n", b"!").replace(b" ", b"!"))
        elif index % 3 == 1:
            parts[-1] = parts[-1][:rng.randrange(len(parts[-1]) + 1)]
        else:
            parts.append(rng.choice(["e\u0301", "ё", "👋🏽", "م", "क्ष", "ß", "a" * 50]).encode())
        yield str(group).encode() + b" " + b" ".join(parts)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--count", type=int, default=100000)
    parser.add_argument("--record", action="store_true")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    swift, rust = build(out)

    def compare(name, cases):
        data = b"".join(case + b"\n" for case in cases)
        expected = subprocess.check_output(swift, input=data)
        actual = subprocess.check_output(rust, input=data)
        if expected != actual:
            for i, (left, right) in enumerate(zip(expected.splitlines(), actual.splitlines(), strict=True)):
                if left != right:
                    raise SystemExit(f"{name} {i}: {cases[i]!r}\nSwift {left}\nRust  {right}")
            raise SystemExit("output length or line endings differ")
        print(f"{name}: {len(cases)} cases, no differences")
        return expected.splitlines()

    fixture = crate / "tests/swift.tsv"
    cases = [line.partition(b"\t")[0] for line in fixture.read_bytes().splitlines()]
    answers = compare("examples", cases)
    rows = [case + b"\t" + answer for case, answer in zip(cases, answers, strict=True)]
    if args.record:
        fixture.write_bytes(b"\n".join(rows) + b"\n")
    else:
        stored = [line.partition(b"\t")[2] for line in fixture.read_bytes().splitlines()]
        if not all(map(same, stored, answers)):
            raise SystemExit("stored Swift answers changed")
    words = (out / "words.txt").read_bytes().splitlines()
    compare("listed words", words)
    compare("limits", [b"0 " + b"x" * n for n in (511, 512, 513)] + [b"1" + b" a" * 512, b"0 " + b"\xff" * 512])
    compare("generated", list(generated(words, args.count)))


if __name__ == "__main__":
    main()
