import argparse
import os
import struct
import subprocess
import sys
import time
from pathlib import Path

crate = Path(__file__).resolve().parent
repository = crate.parents[1]
module = "packages/SwiftMath/Sources/SwiftMath/MathRender/"
sources = ["MTMathListBuilder.swift", "MTMathList.swift", "MTMathAtomFactory.swift", "MTUnicode.swift"]
suffix = ".exe" if os.name == "nt" else ""
unicode_version = 1700

reference = r"""import Foundation

struct Dump {
    var bytes: [UInt8] = []

    mutating func put(_ text: String) { bytes.append(contentsOf: text.utf8) }
    mutating func number(_ value: Int) { put(String(value)) }
    mutating func tenths(_ value: CGFloat) { number(Int((value * 10).rounded())) }
    mutating func quoted(_ text: String) {
        number(text.utf8.count)
        put(":")
        put(text)
    }

    mutating func list(_ list: MTMathList?) {
        guard let list else { return put("-") }
        put("(")
        for value in list.atoms { atom(value) }
        put(")")
    }

    mutating func boundary(_ atom: MTMathAtom?) {
        guard let atom else { return put("-") }
        quoted(atom.nucleus)
    }

    mutating func atom(_ atom: MTMathAtom) {
        number(atom.type.rawValue)
        put(".")
        number(atom.fontStyle.rawValue)
        put(" ")
        quoted(atom.nucleus)
        switch atom {
        case let fraction as MTFraction:
            put(fraction.hasRule ? "F1" : "F0")
            quoted(fraction.leftDelimiter)
            quoted(fraction.rightDelimiter)
            put(fraction.isContinuedFraction ? "c" : "n")
            put(fraction.alignment)
            list(fraction.numerator)
            list(fraction.denominator)
        case let radical as MTRadical:
            put("R")
            list(radical.degree)
            list(radical.radicand)
        case let op as MTLargeOperator:
            put(op.limits ? "O1" : "O0")
            tenths(op.spacing)
            list(op.base)
        case let inner as MTInner:
            put("I")
            boundary(inner.leftBoundary)
            boundary(inner.rightBoundary)
            if let height = inner.delimiterHeight { tenths(height) } else { put("-") }
            list(inner.innerList)
        case let line as MTOverLine:
            put("V")
            list(line.innerList)
        case let line as MTUnderLine:
            put(line.isBoxed ? "B" : "U")
            list(line.innerList)
        case let accent as MTAccent:
            put("A")
            switch accent.kind {
            case .regular: put("regular")
            case let .vector(name): put("vector " + name)
            case let .arrow(name): put("arrow " + name)
            case let .wide(name): put("wide " + name)
            }
            list(accent.innerList)
        case let space as MTMathSpace:
            put("S")
            tenths(space.space)
        case let style as MTMathStyle:
            put("Y")
            number(style.style.rawValue)
        case let table as MTMathTable:
            put("T")
            if let style = table.cellStyle { number(style.rawValue) } else { put("-") }
            put(" ")
            number(table.numColumns)
            put(" ")
            tenths(table.interColumnSpacing)
            put(" ")
            tenths(table.interRowAdditionalSpacing)
            put(" ")
            for column in 0 ..< table.numColumns { put(String(table.get(alignmentForColumn: column).rawValue)) }
            for row in table.cells {
                put("{")
                for cell in row { list(cell) }
                put("}")
            }
        default: break
        }
        if let script = atom.superScript {
            put("^")
            list(script)
        }
        if let script = atom.subScript {
            put("_")
            list(script)
        }
        put(";")
    }

    static func reading(_ latex: String) -> [UInt8] {
        var dump = Dump(), error: NSError?
        if let list = MTMathListBuilder.build(fromString: latex, error: &error) {
            precondition(error == nil)
            dump.put(MTMathListBuilder.buildForAuthoring(fromString: latex) == nil ? "R" : "A")
            dump.list(list)
        } else {
            precondition(MTMathListBuilder.buildForAuthoring(fromString: latex) == nil)
            dump.put("E")
            if let error {
                dump.number(error.code)
                dump.put(" ")
                dump.put(error.localizedDescription)
            }
        }
        return dump.bytes
    }
}

func fingerprint(_ bytes: [UInt8]) -> UInt64 {
    bytes.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
}

final class MTMathListDisplay {}
struct MTFont {}
enum MTTypesetter {
    static func createLineForMathList(_ list: MTMathList?, font: MTFont?, style: MTLineStyle) -> MTMathListDisplay? { nil }
}

func pooled(_ body: () -> Void) {
    #if canImport(ObjectiveC)
    autoreleasepool(invoking: body)
    #else
    body()
    #endif
}

func cases(_ path: String) throws -> [String] {
    let data = [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
    var result: [String] = [], at = 0
    while at < data.count {
        let count = (0 ..< 4).reduce(0) { $0 | Int(data[at + $1]) << (8 * $1) }
        at += 4
        result.append(String(decoding: data[at ..< at + count], as: UTF8.self))
        at += count
    }
    return result
}

func littleEndian(_ value: UInt64, count: Int = 8) -> [UInt8] {
    (0 ..< count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) }
}

func nanoseconds(_ latex: String) -> UInt64 {
    func measured(_ rounds: Int) -> Duration {
        ContinuousClock().measure {
            for _ in 0 ..< rounds {
                pooled {
                    var error: NSError?
                    _ = MTMathListBuilder.build(fromString: latex, error: &error)
                }
            }
        }
    }
    var rounds = 1
    while measured(rounds) < .milliseconds(20) { rounds *= 2 }
    let samples = (0 ..< 11).map { _ in measured(rounds) }.sorted()
    let parts = samples[5].components
    return UInt64((Double(parts.seconds) * 1e9 + Double(parts.attoseconds) * 1e-9) / Double(rounds))
}

func newestLetters() -> UInt64 {
    var newest = 0
    for value in UInt32(0) ... 0x10FFFF {
        if let age = Unicode.Scalar(value)?.properties.age { newest = max(newest, age.major * 100 + age.minor) }
    }
    return UInt64(newest)
}

let arguments = CommandLine.arguments
var output: [UInt8] = []
if arguments[1] == "unicode" { output = littleEndian(newestLetters()) }
for latex in try cases(arguments[2]) {
    pooled {
        switch arguments[1] {
        case "hash": output += littleEndian(fingerprint(Dump.reading(latex)))
        case "dump":
            let bytes = Dump.reading(latex)
            output += littleEndian(UInt64(bytes.count), count: 4) + bytes
        case "time": output += littleEndian(nanoseconds(latex))
        default: break
        }
    }
}
try Data(output).write(to: URL(fileURLWithPath: arguments[3]))
"""

timed = [
    ("short formula", r"x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}"),
    ("matrix of 50x50", r"\begin{pmatrix}" + r"\\".join(["&".join(["x_{12}"] * 50)] * 50) + r"\end{pmatrix}"),
    ("62 roots deep", r"\sqrt" * 62 + " x"),
    ("100 fractions deep, refused", r"\frac{1}{" * 100 + "x" + "}" * 100),
    ("text of 2000 letters", r"\text{" + "The quick brown fox " * 100 + "}"),
]
message = r"""E=mc^2
a^2+b^2=c^2
x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}
\sum_{i=1}^{n}i=\frac{n(n+1)}{2}
\int_0^\infty e^{-x^2}dx=\frac{\sqrt{\pi}}{2}
e^{i\pi}+1=0
\lim_{x\to 0}\frac{\sin x}{x}=1
f'(x)=\lim_{h\to 0}\frac{f(x+h)-f(x)}{h}
\nabla\times\vec{E}=-\frac{\partial\vec{B}}{\partial t}
\begin{pmatrix}1&0\\0&1\end{pmatrix}
|x|=\begin{cases}x&\text{if }x\geq 0\\-x&\text{otherwise}\end{cases}
\hat{H}\psi=E\psi
\left(\frac{a}{b}\right)^n=\frac{a^n}{b^n}
\binom{n}{k}=\frac{n!}{k!(n-k)!}
\mathbb{P}(A\mid B)=\frac{\mathbb{P}(B\mid A)\mathbb{P}(A)}{\mathbb{P}(B)}
\alpha+\beta=\gamma
\sqrt[3]{x^3+y^3}
x_1,x_2,\ldots,x_n
\log_2 8=3
A\cup B\subseteq C""".split("\n")


def swift_source(name, revision):
    if revision is None:
        return (repository / module / name).read_text(encoding="utf-8")
    command = ["git", "show", f"{revision}:{module}{name}"]
    return subprocess.run(command, cwd=repository, check=True, stdout=subprocess.PIPE).stdout.decode("utf-8")


def build_swift(out, revision):
    folder = out / "swift"
    folder.mkdir(exist_ok=True)
    for name in sources:
        (folder / name).write_text(swift_source(name, revision), encoding="utf-8")
    (folder / "main.swift").write_text(reference, encoding="utf-8")
    program = out / ("reference" + suffix)
    subprocess.run(["swiftc", "-O", "-wmo", "-suppress-warnings", "-o", str(program), "main.swift", *sources], cwd=folder, check=True)
    return program


def build_rust(out):
    env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
    subprocess.run(["cargo", "build", "--release", "--example", "compare", "-j", "4"], cwd=crate, env=env, check=True)
    return out / "target/release/examples" / ("compare" + suffix)


def write_cases(path, cases):
    path.write_bytes(b"".join(struct.pack("<I", len(case)) + case for case in cases))


def read_cases(path):
    data, cases, at = path.read_bytes(), [], 0
    while at < len(data):
        end = at + 4 + struct.unpack_from("<I", data, at)[0]
        cases.append(data[at + 4:end])
        at = end
    return cases


def answer(program, mode, cases):
    answers = cases.with_suffix("." + program.stem + "." + mode)
    start = time.perf_counter()
    subprocess.run([str(program), mode, str(cases), str(answers)], check=True)
    return answers, time.perf_counter() - start


def numbers(path):
    data = path.read_bytes()
    return struct.unpack(f"<{len(data) // 8}Q", data)


def has_letters_outside_ascii(case):
    return any(byte >= 0x80 for byte in case)


def compare(swift, rust, path, is_same_unicode):
    cases = read_cases(path)
    (expected, swift_time), (found, rust_time) = (answer(program, "hash", path) for program in (swift, rust))
    expected, found = numbers(expected), numbers(found)
    assert len(expected) == len(found) == len(cases)
    different = [case for case, left, right in zip(cases, expected, found) if left != right]
    older = [] if is_same_unicode else [case for case in different if has_letters_outside_ascii(case)]
    faults = [case for case in different if case not in older]
    print(f"{path.stem}: {len(cases)} formulas, {len(faults)} different, Swift {swift_time:.1f} s, Rust {rust_time:.1f} s")
    if older:
        print(f"{path.stem}: {len(older)} more differ in letters whose Unicode data is older in this Swift")
    if faults:
        short = path.with_name("different.bin")
        write_cases(short, sorted(faults, key=len)[:10])
        answers = [read_cases(answer(program, "dump", short)[0]) for program in (swift, rust)]
        for case, left, right in zip(read_cases(short), *answers):
            print(f"formula {case[:300]!r}\n  Swift {left[:600]!r}\n  Rust  {right[:600]!r}")
    return len(faults)


def record(swift, path):
    fingerprints = numbers(answer(swift, "hash", path)[0])
    (crate / "tests/reading.hashes").write_bytes(b"".join(struct.pack("<I", value & 0xFFFFFFFF) for value in fingerprints))
    lines = (crate / "tests/formulas.txt").read_text(encoding="utf-8").splitlines()
    formulas = [line.replace("\\\\", "\\").encode() for line in lines if line.replace("\\\\", "").count("\\") == 0]
    samples = path.with_name("samples.bin")
    write_cases(samples, formulas)
    answers = read_cases(answer(swift, "dump", samples)[0])
    text = b"".join(formula + b"\n" + result + b"\n" for formula, result in zip(formulas, answers))
    (crate / "tests/reading.txt").write_bytes(text)


def print_times(swift, rust, out):
    path = out / "timed.bin"
    write_cases(path, [formula.encode() for _, formula in timed] + [formula.encode() for formula in message])
    left, right = (numbers(answer(program, "time", path)[0]) for program in (swift, rust))
    rows = [(name, left[index], right[index]) for index, (name, _) in enumerate(timed)]
    rows.append(("message with 100 formulas", 5 * sum(left[len(timed):]), 5 * sum(right[len(timed):])))
    for name, before, after in rows:
        print(f"{name}: Swift {before / 1000:.1f} us, Rust {after / 1000:.2f} us, {before / after:.0f} times faster")


def main():
    parser = argparse.ArgumentParser(description="Compare the Swift reader of formulas with the Rust one")
    parser.add_argument("out", type=Path, help="folder for the programs and the cases")
    parser.add_argument("--revision", help="commit that still has the Swift reader")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--count", type=int, default=100_000, help="number of random formulas")
    parser.add_argument("--time", action="store_true", help="measure both readers")
    parser.add_argument("--record", action="store_true", help="write the answers of Swift into the tests")
    arguments = parser.parse_args()
    sys.stdout.reconfigure(line_buffering=True)
    out = arguments.out.resolve()
    out.mkdir(exist_ok=True, parents=True)
    swift, rust = build_swift(out, arguments.revision), build_rust(out)
    recorded, random = out / "recorded.bin", out / "random.bin"
    subprocess.run([str(rust), "recorded", str(recorded)], check=True)
    subprocess.run([str(rust), "random", str(arguments.seed), str(arguments.count), str(random)], check=True)
    if arguments.record:
        return record(swift, recorded)
    empty = out / "empty.bin"
    write_cases(empty, [])
    version = numbers(answer(swift, "unicode", empty)[0])[0]
    print(f"Unicode of this Swift: {version / 100:.1f}, of the crate: {unicode_version / 100:.1f}")
    faults = sum(compare(swift, rust, path, version == unicode_version) for path in (recorded, random))
    if arguments.time:
        print_times(swift, rust, out)
    raise SystemExit(1 if faults else 0)


if __name__ == "__main__":
    main()
