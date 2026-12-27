#!/usr/bin/env python3
"""Runs LottieKeyPathColors.swift of the app, with the key paths of TLottieNative.cpp, beside key_paths."""
import json, pathlib, random, struct, subprocess, sys, tempfile

here = pathlib.Path(__file__).resolve().parent
sources = here.parent.parent / "packages/TelegramXPC/Sources"

header = """
#include <stdbool.h>
#include <stddef.h>
typedef struct tlottie_native_key_path tlottie_native_key_path;
tlottie_native_key_path *tlottie_native_key_path_new(const char *text);
void tlottie_native_key_path_free(tlottie_native_key_path *path);
bool tlottie_native_key_path_enter(const tlottie_native_key_path *path, const char *name, size_t *depth);
bool tlottie_native_key_path_selects(const tlottie_native_key_path *path, const char *name, size_t depth);
"""

driver = r'''
struct LottieColorValue { let keyPath: String; let red: Double; let green: Double; let blue: Double }
let rounds = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1])! : 0
let digits = Array("0123456789abcdef".utf8)
var sink = 0
func bytes(_ word: Substring) -> [UInt8] {
    let h = Array(word.utf8)
    func value(_ c: UInt8) -> UInt8 { c < 58 ? c - 48 : c - 87 }
    return stride(from: 1, to: h.count, by: 2).map { value(h[$0]) << 4 | value(h[$0 + 1]) }
}
while let line = readLine() {
    var words = line.split(separator: " ").makeIterator()
    let json = bytes(words.next()!)
    let colors = (0 ..< Int(words.next()!)!).map { _ -> LottieColorValue in
        let path = String(decoding: bytes(words.next()!), as: UTF8.self)
        func next() -> Double { Double(bitPattern: UInt64(words.next()!, radix: 16)!) }
        return LottieColorValue(keyPath: path, red: next(), green: next(), blue: next())
    }
    func run() -> [UInt8] {
        var painter = LottieKeyPathColors(json)
        return painter.apply(colors)
    }
    if rounds == 0 {
        var out: [UInt8] = [104]
        for b in run() { out.append(digits[Int(b >> 4)]); out.append(digits[Int(b & 15)]) }
        print(String(decoding: out, as: UTF8.self))
        continue
    }
    var times: [Double] = []
    for _ in 0 ..< 15 {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< rounds { sink &+= run().count }
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1000 / Double(rounds))
    }
    print(String(format: "%.2f", times.sorted()[7]))
}
if sink == 1 { print(sink) }
'''

def build(folder):
    folder = pathlib.Path(folder)
    native = (sources / "TLottieNative/TLottieNative.cpp").read_text()
    matcher = native[native.index("class KeyPath {"):native.index("\n}\n", native.index("class KeyPath {"))]
    start = native.index("tlottie_native_key_path *tlottie_native_key_path_new")
    calls = native[start:]
    (folder / "bridge.h").write_text(header)
    (folder / "path.cpp").write_text(
        "#include <sstream>\n#include <string>\n#include <string_view>\n#include <vector>\n"
        + matcher + '\nextern "C" {\n#include "bridge.h"\n}\nstruct tlottie_native_key_path { KeyPath path; };\nextern "C" {\n'
        + calls.replace(" noexcept", "") + "\n}\n")
    swift = (sources / "LottieRenderPortable/LottieKeyPathColors.swift").read_text()
    for line in ("import LottieRenderCore\n", "import TLottieNative\n"):
        swift = swift.replace(line, "")
    (folder / "main.swift").write_text(swift.replace("package ", "") + driver)
    subprocess.run(["g++", "-O2", "-std=c++17", "-c", "path.cpp", "-o", "path.o"], cwd=folder, check=True)
    subprocess.run(["swiftc", "-O", "-import-objc-header", "bridge.h", "main.swift", "path.o", "-lstdc++", "-o", "swift-paths"],
                   cwd=folder, check=True)
    return folder / "swift-paths"

names = ["a", "b", "Layer 1", "fill", "__", "*", "**", "é", "звезда", "", "a.b", "q\"q", "x\\y", "Fill 1"]

def shape(r, depth):
    kind = r.choice(["gr", "gr", "fl", "st", "sh", "tr"]) if depth < 4 else r.choice(["fl", "st", "sh"])
    out = {"ty": kind, "nm": r.choice(names)}
    if kind == "gr":
        out["it"] = [shape(r, depth + 1) for _ in range(r.randint(0, 4))]
    if kind in ("fl", "st"):
        out["c"] = r.choice([{"a": 0, "k": [1, 0.5, 0, 1]}, {"a": 1, "k": [{"t": 0, "s": [1, 0, 0, 1]}]}, [1, 2], 5, "c"])
    if r.random() < 0.5:
        out["o"] = {"a": 0, "k": [r.random() for _ in range(r.randint(0, 4))]}
    items = list(out.items())
    r.shuffle(items)
    return dict(items)

def layer(r, assets):
    kind = r.choice([4, 4, 4, 0, 1, 4.0, "4"])
    out = {"ty": kind, "nm": r.choice(names)}
    if kind == 0:
        out["refId"] = r.choice(assets) if assets else "none"
    else:
        out["shapes"] = [shape(r, 0) for _ in range(r.randint(0, 4))]
    return out

def sticker(r, layers, assets):
    ids = [f"comp_{i}" for i in range(assets)]
    return {"v": "5.5", "fr": 60, "assets": [{"id": i, "layers": [layer(r, ids) for _ in range(r.randint(0, 3))]} for i in ids],
            "layers": [layer(r, ids) for _ in range(layers)]}

def key_path(r):
    return ".".join(r.choice(names[:10] + ["*", "**", "**", "gr"]) for _ in range(r.randint(1, 5))) + r.choice(["", "", "", "."])

def line(data, colors):
    words = ["h" + data.hex(), str(len(colors))]
    for path, rgb in colors:
        words.append("h" + path.encode().hex())
        words += [struct.pack(">d", v).hex() for v in rgb]
    return " ".join(words)

def colour(r):
    return [r.choice([0.0, 1.0, 0.5, r.random(), 1e-7, 1 / 3]) for _ in range(3)]

def cases(count):
    r = random.Random(7)
    for i in range(count):
        data = json.dumps(sticker(r, r.randint(0, 4), r.randint(0, 3)), ensure_ascii=r.random() < 0.3,
                          separators=r.choice([(",", ":"), (", ", ": ")]), indent=r.choice([None, None, 1])).encode()
        if i % 4 == 0 and data:
            data = bytearray(data)
            for _ in range(r.randint(1, 6)):
                at = r.randrange(len(data))
                change = r.randrange(4)
                if change == 0:
                    del data[at:]
                elif change == 1:
                    data[at] = r.choice(b'{}[]",:\\ u0x')
                elif change == 2:
                    data[at] = r.randrange(256)
                else:
                    data[at:at] = data[r.randrange(len(data) + 1):][:40]
                if not data:
                    break
        yield line(bytes(data), [(key_path(r), colour(r)) for _ in range(r.randint(0, 3))])

def real_like(r, layers, keys):
    def frames():
        return {"a": 1, "k": [{"t": t, "s": [round(r.uniform(-512, 512), 3), round(r.uniform(-512, 512), 3), 0],
                               "i": {"x": [0.667], "y": [1]}, "o": {"x": [0.333], "y": [0]}} for t in range(keys)]}
    def group(n):
        return {"ty": "gr", "nm": f"Group {n}", "np": 3, "it": [
            {"ty": "sh", "nm": "Path 1", "ks": frames()},
            {"ty": "fl", "nm": "Fill 1", "c": {"a": 0, "k": [1, 0.69, 0.22, 1]}, "o": {"a": 0, "k": 100}},
            {"ty": "tr", "p": {"a": 0, "k": [0, 0]}, "a": {"a": 0, "k": [0, 0]}, "s": {"a": 0, "k": [100, 100]}}]}
    return {"v": "5.5.2", "fr": 60, "ip": 0, "op": 180, "w": 512, "h": 512, "layers": [
        {"ddd": 0, "ind": i, "ty": 4, "nm": f"Layer {i}", "sr": 1, "ks": {"p": frames()}, "shapes": [group(1), group(2)],
         "ip": 0, "op": 180} for i in range(layers)]}

def run(program, data, *more):
    return subprocess.run([str(program), *more], input=data, capture_output=True, text=True, check=True).stdout.splitlines()

if __name__ == "__main__":
    rust = sys.argv[1]
    total = int(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2].isdigit() else 100000
    with tempfile.TemporaryDirectory() as folder:
        swift = build(folder)
        inputs = list(cases(total))
        data = "\n".join(inputs) + "\n"
        answers = [run(swift, data), run(rust, data)]
        refused = sum(b == "refused" for b in answers[1])
        differ = [(i, a, b) for i, a, b in zip(inputs, *answers) if a != b and b != "refused"]
        changed = sum(a != i.split(" ")[0] for i, a in zip(inputs, answers[0]))
        if differ:
            i, a, b = min(differ, key=lambda d: len(d[0]))
            print("shortest difference:", bytes.fromhex(i.split()[0][1:]), i.split()[1:], bytes.fromhex(a[1:]), bytes.fromhex(b[1:]))
        print(f"{total} inputs, {len(answers[0])} and {len(answers[1])} answers, {len(differ)} differences, "
              f"{refused} refused, {changed} changed by Swift")
        if "--record" in sys.argv:
            keep = [i for i in range(total) if len(inputs[i]) + len(answers[1][i]) < 1800 and answers[1][i] != "refused"]
            keep = [i for i in keep if answers[0][i] != inputs[i].split(" ")[0]][:150] + keep[:50]
            (here / "tests/key_paths.txt").write_text("".join(f"{inputs[i]}\n{answers[0][i]}\n" for i in keep))
        r = random.Random(3)
        colors = [("Layer 3.**", [1.0, 0.0, 0.0]), ("**.Fill 1", [0.0, 0.5, 1.0])]
        sizes = [(3, 2), (20, 6), (60, 30)]
        files = [json.dumps(real_like(r, *s), separators=(",", ":")).encode() for s in sizes]
        bench = "".join(line(f, colors) + "\n" for f in files)
        for name, program in (("Swift", swift), ("Rust", rust)):
            for f, value in zip(files, run(program, bench, "200")):
                print(f"{name} | {len(f)} bytes, 2 key paths | {value} us")
        sys.exit(1 if differ or len(answers[0]) != total or len(answers[1]) != total else 0)
